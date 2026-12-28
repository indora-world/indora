// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

//! Accounts, devices and refresh tokens in SQLite (WAL mode). All queries are
//! parameterised. Migrations in server/migrations run at start-up.

use std::str::FromStr;
use std::time::Duration;

use serde::Serialize;
use sqlx::sqlite::{SqliteConnectOptions, SqliteJournalMode, SqlitePool, SqlitePoolOptions, SqliteSynchronous};

use crate::directory::OpenGroup;

#[derive(Clone)]
pub struct Db {
    pool: SqlitePool,
}

#[derive(Clone, Debug, Serialize, PartialEq)]
pub struct Account {
    pub id: String,
    pub name: String,
    pub kit: u8,
    /// 0 = male, 1 = female; the game may add more.
    pub figure: u8,
    pub created_at: i64,
    /// The last sign-in; accounts unused for `Config::account_idle` are deleted.
    pub last_seen_at: i64,
}

pub enum RefreshUse {
    /// First use: the caller issues the next token of the same family.
    Valid {
        account_id: String,
        family: String,
    },
    /// Already used once: the family has been revoked.
    Reused,
    Invalid,
}

type AccountRow = (String, String, i64, i64, i64, i64);

fn account(r: AccountRow) -> Account {
    Account { id: r.0, name: r.1, kit: r.2.clamp(0, 255) as u8, figure: r.3.clamp(0, 255) as u8, created_at: r.4, last_seen_at: r.5 }
}

impl Db {
    /// `path` is a file name or `:memory:`.
    pub async fn open(path: &str) -> anyhow::Result<Db> {
        let memory = path == ":memory:";
        let opts = if memory {
            SqliteConnectOptions::from_str("sqlite::memory:")?
        } else {
            if let Some(dir) = std::path::Path::new(path).parent() {
                std::fs::create_dir_all(dir)?;
            }
            SqliteConnectOptions::new().filename(path).create_if_missing(true)
        }
        .journal_mode(SqliteJournalMode::Wal)
        .synchronous(SqliteSynchronous::Normal)
        .foreign_keys(true)
        // Deleted rows are overwritten, not just marked free.
        .pragma("secure_delete", "ON")
        .busy_timeout(Duration::from_secs(5));
        // An in-memory database exists per connection, so tests use one.
        let pool = SqlitePoolOptions::new()
            .max_connections(if memory { 1 } else { 8 })
            .acquire_timeout(Duration::from_secs(5))
            .connect_with(opts)
            .await?;
        sqlx::migrate!("./migrations").run(&pool).await?;
        Ok(Db { pool })
    }

    pub async fn ping(&self) -> bool {
        sqlx::query("SELECT 1").execute(&self.pool).await.is_ok()
    }

    /// The account and stored secret hash of a device.
    pub async fn device(&self, device_id: &str) -> anyhow::Result<Option<(String, Vec<u8>)>> {
        Ok(sqlx::query_as("SELECT account_id, secret_hash FROM devices WHERE device_id = ?1")
            .bind(device_id)
            .fetch_optional(&self.pool)
            .await?)
    }

    pub async fn create_account(&self, name: &str, device_id: &str, secret_hash: &[u8], now: i64) -> anyhow::Result<Account> {
        let id = uuid::Uuid::new_v4().to_string();
        let mut tx = self.pool.begin().await?;
        sqlx::query("INSERT INTO accounts (id, name, created_at, last_seen_at) VALUES (?1, ?2, ?3, ?3)")
            .bind(&id)
            .bind(name)
            .bind(now)
            .execute(&mut *tx)
            .await?;
        sqlx::query("INSERT INTO devices (device_id, account_id, secret_hash, created_at) VALUES (?1, ?2, ?3, ?4)")
            .bind(device_id)
            .bind(&id)
            .bind(secret_hash)
            .bind(now)
            .execute(&mut *tx)
            .await?;
        tx.commit().await?;
        Ok(Account { id, name: name.into(), kit: 0, figure: 0, created_at: now, last_seen_at: now })
    }

    pub async fn account(&self, id: &str) -> anyhow::Result<Option<Account>> {
        let row: Option<AccountRow> = sqlx::query_as("SELECT id, name, kit, figure, created_at, last_seen_at FROM accounts WHERE id = ?1")
            .bind(id)
            .fetch_optional(&self.pool)
            .await?;
        Ok(row.map(account))
    }

    pub async fn update_account(
        &self,
        id: &str,
        name: Option<&str>,
        kit: Option<u8>,
        figure: Option<u8>,
    ) -> anyhow::Result<Option<Account>> {
        let row: Option<AccountRow> = sqlx::query_as(
            "UPDATE accounts SET name = COALESCE(?2, name), kit = COALESCE(?3, kit), figure = COALESCE(?4, figure)
             WHERE id = ?1 RETURNING id, name, kit, figure, created_at, last_seen_at",
        )
        .bind(id)
        .bind(name)
        .bind(kit.map(i64::from))
        .bind(figure.map(i64::from))
        .fetch_optional(&self.pool)
        .await?;
        Ok(row.map(account))
    }

    /// Deletes the account with its devices and tokens (right to erasure).
    pub async fn delete_account(&self, id: &str) -> anyhow::Result<bool> {
        let r = sqlx::query("DELETE FROM accounts WHERE id = ?1").bind(id).execute(&self.pool).await?;
        Ok(r.rows_affected() > 0)
    }

    /// Deletes accounts whose last sign-in was before `before` (storage limitation).
    pub async fn delete_idle(&self, before: i64) -> anyhow::Result<u64> {
        let r = sqlx::query("DELETE FROM accounts WHERE last_seen_at < ?1").bind(before).execute(&self.pool).await?;
        Ok(r.rows_affected())
    }

    pub async fn touch(&self, id: &str, now: i64) -> anyhow::Result<()> {
        sqlx::query("UPDATE accounts SET last_seen_at = ?2 WHERE id = ?1").bind(id).bind(now).execute(&self.pool).await?;
        Ok(())
    }

    pub async fn store_refresh(&self, hash: &[u8], account_id: &str, family: &str, expires_at: i64) -> anyhow::Result<()> {
        sqlx::query("INSERT INTO refresh_tokens (token_hash, account_id, family, expires_at) VALUES (?1, ?2, ?3, ?4)")
            .bind(hash)
            .bind(account_id)
            .bind(family)
            .bind(expires_at)
            .execute(&self.pool)
            .await?;
        Ok(())
    }

    /// Marks a refresh token used, atomically. A second use revokes the family.
    pub async fn use_refresh(&self, hash: &[u8], now: i64) -> anyhow::Result<RefreshUse> {
        let row: Option<(String, String)> = sqlx::query_as(
            "UPDATE refresh_tokens SET used = 1 WHERE token_hash = ?1 AND used = 0 AND expires_at > ?2
             RETURNING account_id, family",
        )
        .bind(hash)
        .bind(now)
        .fetch_optional(&self.pool)
        .await?;
        if let Some((account_id, family)) = row {
            return Ok(RefreshUse::Valid { account_id, family });
        }
        let old: Option<(String, i64)> =
            sqlx::query_as("SELECT family, used FROM refresh_tokens WHERE token_hash = ?1").bind(hash).fetch_optional(&self.pool).await?;
        match old {
            Some((family, 1)) => {
                self.revoke_family(&family).await?;
                Ok(RefreshUse::Reused)
            }
            _ => Ok(RefreshUse::Invalid),
        }
    }

    pub async fn family_of(&self, hash: &[u8]) -> anyhow::Result<Option<String>> {
        let row: Option<(String,)> =
            sqlx::query_as("SELECT family FROM refresh_tokens WHERE token_hash = ?1").bind(hash).fetch_optional(&self.pool).await?;
        Ok(row.map(|r| r.0))
    }

    pub async fn revoke_family(&self, family: &str) -> anyhow::Result<()> {
        sqlx::query("DELETE FROM refresh_tokens WHERE family = ?1").bind(family).execute(&self.pool).await?;
        Ok(())
    }

    /// Keeps these open group rides for the next start, in place of the last ones.
    pub async fn save_groups(&self, groups: &[OpenGroup]) -> anyhow::Result<()> {
        let mut tx = self.pool.begin().await?;
        sqlx::query("DELETE FROM group_rides").execute(&mut *tx).await?;
        for g in groups {
            sqlx::query("INSERT INTO group_rides (code, map) VALUES (?1, ?2)").bind(&g.code).bind(&g.map).execute(&mut *tx).await?;
        }
        tx.commit().await?;
        Ok(())
    }

    pub async fn groups(&self) -> anyhow::Result<Vec<OpenGroup>> {
        let rows: Vec<(String, String)> = sqlx::query_as("SELECT code, map FROM group_rides").fetch_all(&self.pool).await?;
        Ok(rows.into_iter().map(|(code, map)| OpenGroup { code, map }).collect())
    }

    /// Removes expired tokens and used ones past the reuse-detection window.
    pub async fn purge(&self, now: i64) -> anyhow::Result<u64> {
        let r = sqlx::query("DELETE FROM refresh_tokens WHERE expires_at <= ?1").bind(now).execute(&self.pool).await?;
        Ok(r.rows_affected())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn accounts_and_tokens() {
        let db = Db::open(":memory:").await.unwrap();
        assert!(db.ping().await);
        let a = db.create_account("Flo", "dev1", &[1, 2, 3], 100).await.unwrap();
        assert_eq!(db.device("dev1").await.unwrap().unwrap(), (a.id.clone(), vec![1, 2, 3]));
        let b = db.update_account(&a.id, Some("Flo R"), Some(3), Some(1)).await.unwrap().unwrap();
        assert_eq!((b.name.as_str(), b.kit, b.figure), ("Flo R", 3, 1));
        let c = db.update_account(&a.id, None, None, None).await.unwrap().unwrap();
        assert_eq!(b, c);

        db.store_refresh(&[9; 32], &a.id, "fam", 1000).await.unwrap();
        db.store_refresh(&[8; 32], &a.id, "fam", 1000).await.unwrap();
        assert!(matches!(db.use_refresh(&[9; 32], 500).await.unwrap(), RefreshUse::Valid { .. }));
        assert!(matches!(db.use_refresh(&[9; 32], 500).await.unwrap(), RefreshUse::Reused));
        // The whole family is gone after a reuse.
        assert!(matches!(db.use_refresh(&[8; 32], 500).await.unwrap(), RefreshUse::Invalid));
        db.store_refresh(&[7; 32], &a.id, "fam2", 400).await.unwrap();
        assert!(matches!(db.use_refresh(&[7; 32], 500).await.unwrap(), RefreshUse::Invalid));
        assert_eq!(db.purge(500).await.unwrap(), 1);

        assert!(db.delete_account(&a.id).await.unwrap());
        assert!(db.device("dev1").await.unwrap().is_none());
        assert!(db.account(&a.id).await.unwrap().is_none());
    }

    #[tokio::test]
    async fn unused_accounts_are_deleted() {
        let db = Db::open(":memory:").await.unwrap();
        let old = db.create_account("Old", "dev-old", &[1], 100).await.unwrap();
        let back = db.create_account("Back", "dev-back", &[2], 100).await.unwrap();
        db.store_refresh(&[1; 32], &old.id, "fam", 9000).await.unwrap();
        db.touch(&back.id, 500).await.unwrap();
        assert_eq!(db.account(&back.id).await.unwrap().unwrap().last_seen_at, 500);
        assert_eq!(db.delete_idle(500).await.unwrap(), 1);
        assert!(db.account(&old.id).await.unwrap().is_none());
        assert!(db.device("dev-old").await.unwrap().is_none());
        assert!(db.family_of(&[1; 32]).await.unwrap().is_none());
        assert!(db.account(&back.id).await.unwrap().is_some());
    }

    #[tokio::test]
    async fn open_groups_replace_the_last_ones() {
        let db = Db::open(":memory:").await.unwrap();
        let group = |code: &str| OpenGroup { code: code.into(), map: "valley".into() };
        db.save_groups(&[group("AAAAAA"), group("BBBBBB")]).await.unwrap();
        db.save_groups(&[group("BBBBBB")]).await.unwrap();
        assert_eq!(db.groups().await.unwrap(), [group("BBBBBB")]);
    }

    /// A database from before 0003 keeps its accounts and loses the weights.
    #[tokio::test]
    async fn the_weight_column_goes() {
        let pool = SqlitePoolOptions::new().max_connections(1).connect("sqlite::memory:").await.unwrap();
        for sql in [
            include_str!("../migrations/0001_accounts.sql"),
            include_str!("../migrations/0002_figure.sql"),
            "INSERT INTO accounts (id, name, kit, weight_kg, created_at, last_seen_at) VALUES ('a', 'Flo', 3, 81.5, 1, 2)",
            "INSERT INTO devices VALUES ('dev', 'a', x'01', 1)",
            include_str!("../migrations/0003_no_weight.sql"),
        ] {
            sqlx::raw_sql(sql).execute(&pool).await.unwrap();
        }
        let db = Db { pool };
        let a = db.account("a").await.unwrap().unwrap();
        assert_eq!((a.name.as_str(), a.kit, a.created_at, a.last_seen_at), ("Flo", 3, 1, 2));
        assert!(db.device("dev").await.unwrap().is_some());
        assert!(sqlx::query("SELECT weight_kg FROM accounts").execute(&db.pool).await.is_err());
    }

    /// Nothing of a deleted account is left in the database file.
    #[tokio::test]
    async fn deleting_overwrites_the_data() {
        let dir = std::env::temp_dir().join(format!("indora-db-{}", crate::auth::random_id(8)));
        let file = dir.join("t.db");
        let has = |name: &str| std::fs::read(&file).unwrap().windows(name.len()).any(|w| w == name.as_bytes());
        for delete in [false, true] {
            let db = Db::open(file.to_str().unwrap()).await.unwrap();
            if delete {
                let (id, _) = db.device("dev").await.unwrap().unwrap();
                assert!(db.delete_account(&id).await.unwrap());
            } else {
                db.create_account("Quetzalcoatlus", "dev", &[1], 1).await.unwrap();
            }
            db.pool.close().await; // writes the WAL back into the file
            assert_eq!(has("Quetzalcoatlus"), !delete);
        }
        let _ = std::fs::remove_dir_all(&dir);
    }
}
