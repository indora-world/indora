// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

//! Android start-up. btleplug needs the Java virtual machine and the app's class
//! loader, which only a call coming from Java has: the app's plugin
//! (`packaging/android/`) loads this library and calls `nativeInit` before the
//! engine starts.

use std::sync::atomic::{AtomicBool, Ordering};

use jni::errors::ThrowRuntimeExAndDefault;
use jni::objects::JObject;
use jni::sys::jboolean;
use jni::EnvUnowned;

static READY: AtomicBool = AtomicBool::new(false);

/// Whether Bluetooth was set up; false on a device without it.
pub fn ready() -> bool {
    READY.load(Ordering::Acquire)
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_world_indora_app_IndoraPlugin_nativeInit<'local>(
    mut env: EnvUnowned<'local>,
    _plugin: JObject<'local>,
) -> jboolean {
    env.with_env(|env| -> jni::errors::Result<jboolean> {
        let ok = btleplug::platform::init(env).is_ok();
        READY.store(ok, Ordering::Release);
        // A phone without Bluetooth is not an error of the app: no exception.
        env.exception_clear();
        Ok(ok.into())
    })
    .resolve::<ThrowRuntimeExAndDefault>()
}
