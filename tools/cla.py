# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

"""Contributor License Agreement: who still has to accept it, and who just did.

Run by .github/workflows/cla.yml, which passes the event of the pull request or
the comment in GITHUB_EVENT_PATH and a token in GITHUB_TOKEN:

    python -I tools/cla.py check    fail while an author of the pull request has not signed
    python -I tools/cla.py sign     record the author of the comment, then repeat the check

Anybody can try the check, for example without a token on a public repository:

    python -I tools/cla.py check indora-world/indora 8

Signatures are entries in signatures/gbr-v1.json on the branch cla-signatures. A
new version of the agreement gets a new file and a new sentence, here and in
CLA.md and CONTRIBUTING.md.
"""
import base64
import json
import os
import sys
import time
import urllib.error
import urllib.request

BRANCH = "cla-signatures"
FILE = "signatures/gbr-v1.json"
SENTENCE = "I have read the Indora GbR CLA and I agree to it."
# The partners of the GbR, and bots, which cannot sign.
ALLOWED = {"flfue", "arfoll", "dependabot[bot]", "github-actions[bot]"}
WORKFLOW = "cla.yml"


def api(path: str, method: str = "GET", body: dict | None = None):
    request = urllib.request.Request(
        os.environ.get("GITHUB_API_URL", "https://api.github.com") + "/" + path,
        data=None if body is None else json.dumps(body).encode(), method=method,
        headers={"Accept": "application/vnd.github+json", "X-GitHub-Api-Version": "2022-11-28",
                 "User-Agent": "cla-check"})
    if token := os.environ.get("GITHUB_TOKEN"):
        request.add_header("Authorization", f"Bearer {token}")
    with urllib.request.urlopen(request, timeout=30) as answer:
        text = answer.read()
    return json.loads(text) if text else None


def signatures(repo: str) -> tuple[list[dict], str | None]:
    """The recorded signatures, and the version of the file (None before the first one)."""
    try:
        file = api(f"repos/{repo}/contents/{FILE}?ref={BRANCH}")
    except urllib.error.HTTPError as e:
        if e.code == 404:
            return [], None
        raise
    return json.loads(base64.b64decode(file["content"]))["signedContributors"], file["sha"]


def authors(repo: str, pull: dict) -> tuple[dict[int, str], list[str]]:
    """GitHub accounts behind a pull request (id to name), and commits without one."""
    found = {pull["user"]["id"]: pull["user"]["login"]}
    unknown = []
    count = 0
    # GitHub lists no more than 250 commits of a pull request.
    for page in range(1, 4):
        commits = api(f"repos/{repo}/pulls/{pull['number']}/commits?per_page=100&page={page}")
        count += len(commits)
        for c in commits:
            if c["author"]:
                found[c["author"]["id"]] = c["author"]["login"]
            else:
                unknown.append(c["sha"][:7])
        if len(commits) < 100:
            break
    if count < pull["commits"]:
        sys.exit(f"Only {count} of {pull['commits']} commits can be read. Split the pull request.")
    return found, unknown


def check(repo: str, number: int) -> int:
    pull = api(f"repos/{repo}/pulls/{number}")
    found, unknown = authors(repo, pull)
    signed = {s["id"] for s in signatures(repo)[0]}
    missing = sorted(name for i, name in found.items() if name not in ALLOWED and i not in signed)
    lines = []
    if missing:
        lines += [f"Still to accept the Contributor License Agreement: {', '.join(missing)}.",
                  f"Read https://github.com/{repo}/blob/main/CLA.md and, if you agree, reply on the "
                  "pull request with this sentence and nothing else:", "", f"    {SENTENCE}", "",
                  "The check then runs again by itself."]
    if unknown:
        lines += [f"The e-mail address of these commits belongs to no GitHub account: {', '.join(unknown)}.",
                  "Add the address to your account, or change the author of the commits."]
    if not lines:
        print(f"Everybody has accepted the agreement: {', '.join(sorted(found.values()))}")
        return 0
    print("\n".join(lines))
    if summary := os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(summary, "a", encoding="utf-8") as f:
            f.write("\n".join(lines) + "\n")
        print("::error title=Contributor License Agreement::" + "%0A".join(lines))
    return 1


def sign(repo: str, event: dict) -> int:
    comment, number = event["comment"], event["issue"]["number"]
    user = comment["user"]
    if " ".join(comment["body"].split()) != SENTENCE:
        print("The comment is not the sentence alone: nothing recorded.")
        return 0
    pull = api(f"repos/{repo}/pulls/{number}")
    if user["id"] not in authors(repo, pull)[0]:
        print(f"{user['login']} is no author of this pull request: nothing recorded.")
        return 0
    entry = {"name": user["login"], "id": user["id"], "comment_id": comment["id"],
             "created_at": comment["created_at"], "repoId": event["repository"]["id"],
             "pullRequestNo": number}
    for attempt in range(5):
        entries, version = signatures(repo)
        if any(s["id"] == user["id"] for s in entries):
            print(f"{user['login']} has signed before.")
            break
        text = json.dumps({"signedContributors": [*entries, entry]}, indent=2, ensure_ascii=False) + "\n"
        body = {"message": f"Record the CLA signature of {user['login']}", "branch": BRANCH,
                "content": base64.b64encode(text.encode()).decode()}
        if version:
            body["sha"] = version
        try:
            api(f"repos/{repo}/contents/{FILE}", "PUT", body)
            print(f"Recorded the signature of {user['login']}.")
            break
        except urllib.error.HTTPError as e:
            # Somebody else signed in the same moment: read the file again.
            if e.code not in (409, 422) or attempt == 4:
                raise
            time.sleep(attempt + 1)
    api(f"repos/{repo}/issues/comments/{comment['id']}/reactions", "POST", {"content": "+1"})
    return repeat_check(repo, pull["head"]["sha"])


def repeat_check(repo: str, commit: str) -> int:
    """Run the failed check of the newest commit again, once it has finished."""
    for _ in range(12):
        runs = api(f"repos/{repo}/actions/workflows/{WORKFLOW}/runs"
                   f"?event=pull_request&head_sha={commit}&per_page=1")["workflow_runs"]
        if not runs:
            print("There is no check to repeat.")
            return 0
        if runs[0]["status"] == "completed":
            if runs[0]["conclusion"] != "success":
                api(f"repos/{repo}/actions/runs/{runs[0]['id']}/rerun", "POST")
                print("The check runs again.")
            return 0
        time.sleep(5)
    print("The check is still waiting or running; run it again by hand if it fails.")
    return 0


def main() -> int:
    if len(sys.argv) == 4 and sys.argv[1] == "check":
        return check(sys.argv[2], int(sys.argv[3]))
    if len(sys.argv) != 2 or sys.argv[1] not in ("check", "sign"):
        sys.exit(__doc__)
    with open(os.environ["GITHUB_EVENT_PATH"], encoding="utf-8") as f:
        event = json.load(f)
    repo = event["repository"]["full_name"]
    return sign(repo, event) if sys.argv[1] == "sign" else check(repo, event["pull_request"]["number"])


if __name__ == "__main__":
    sys.exit(main())
