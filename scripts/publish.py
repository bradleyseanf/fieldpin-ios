"""Publish Fieldpin source only after the checked main branch succeeds."""
from release_gate import authorize, run, tagged, verify_builds
from verify import ROOT, require, source

REPO = "bradleyseanf/fieldpin-ios"


def publish():
    sha = authorize(REPO)
    info = source()
    version, build = info["MARKETING_VERSION"], info["CURRENT_PROJECT_VERSION"]
    tag = "v" + version
    if tagged(REPO, tag):
        print(f"{tag} already exists. Leaving it unchanged.")
        return
    title = f"Fieldpin {version} (build {build})"
    notes = ROOT / "docs/RELEASE.md"
    require(notes.is_file() and not notes.is_symlink() and notes.read_text().startswith("# " + title + "\n"),
            "Check release notes and version.")
    verify_builds(REPO, "ios", sha)
    require(not tagged(REPO, tag), "A tag was created during verification.")
    print(run("gh", "release", "create", tag, "--repo", REPO, "--target", sha, "--title", title,
              "--notes-file", str(notes), "--latest"))


if __name__ == "__main__":
    publish()
