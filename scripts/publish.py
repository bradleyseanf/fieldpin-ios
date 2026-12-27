"""Publish source from a successful owner-dispatched commit. No signing secrets."""
import json
import os
import subprocess

from verify import ROOT, require, source

REPO = "bradleyseanf/fieldpin-ios"


def run(*args):
    return subprocess.check_output(args, cwd=ROOT, text=True, timeout=45).strip()


def api(resource):
    return json.loads(run("gh", "api", f"repos/{REPO}/{resource}"))


def publish():
    env = os.environ
    require(env.get("GITHUB_REPOSITORY") == REPO and env.get("GITHUB_REF") == "refs/heads/main"
            and env.get("GITHUB_ACTOR") == REPO.split("/")[0]
            and env.get("GITHUB_TRIGGERING_ACTOR") == env["GITHUB_ACTOR"]
            and env.get("GITHUB_EVENT_NAME") == "workflow_dispatch", "Owner dispatch on main required.")
    sha = env["GITHUB_SHA"]
    require(run("git", "rev-parse", "HEAD") == sha, "Unexpected checkout.")
    info = source()
    version, build = info["MARKETING_VERSION"], info["CURRENT_PROJECT_VERSION"]
    tag = "v" + version
    title = f"Fieldpin {version} (build {build})"
    notes = ROOT / "docs/RELEASE.md"
    require(notes.is_file() and not notes.is_symlink() and notes.read_text().startswith("# " + title + "\n"),
            "Check release notes and version.")
    require(not any(item["ref"] == "refs/tags/" + tag for item in api("git/matching-refs/tags/" + tag)),
            "Tag already exists.")
    for branch in ("dev", "main"):
        job = api(f"actions/workflows/ios.yml/runs?branch={branch}&head_sha={sha}&event=push&per_page=1")
        runs = job["workflow_runs"]
        require(runs and runs[0]["head_sha"] == sha and runs[0]["conclusion"] == "success",
                "Wait for passing CI on " + branch)
        require(api("git/ref/heads/" + branch)["object"]["sha"] == sha, "Branch changed.")
    print(run("gh", "release", "create", tag, "--repo", REPO, "--target", sha, "--title", title,
              "--notes-file", str(notes), "--latest"))


if __name__ == "__main__":
    publish()
