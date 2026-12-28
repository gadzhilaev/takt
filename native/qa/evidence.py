"""Names of device evidence. A previous run's files do not count as a new pass."""

SHARED = {
    "projects": (
        "project-members",
        "project-renamed",
        "project-delete",
        "project-deleted",
        "project-left",
    ),
    "login": ("login", "projects-empty"),
    "history": ("task-author", "task-history", "task-confirm", "task-deleted"),
    "remote-delete": ("task-deleted-elsewhere", "task-removed-from-board"),
    "card": ("card-blocked", "card-deadline"),
    "drag": (
        "move-before",
        "move-after",
        "move-relaunched",
        "move-error",
        "move-rollback",
    ),
    "reorder": ("reorder-before", "reorder-after", "reorder-back"),
    "search": (
        "search-title",
        "search-description",
        "search-completed",
        "search-empty",
        "search-closed",
    ),
}
IOS = {
    "invite": ("invite-preview", "invite-board"),
    "web": ("board-web",),
    "columns": ("column-new", "column-edited", "column-confirm", "column-deleted"),
    "recovery": (
        "projects-unavailable",
        "projects-recovered",
        "board-renewed",
        "board-unavailable",
        "board-recovered",
        "session-expired",
    ),
}


def expected(platform, scenario, dataset):
    if scenario == "board":
        if dataset == "large":
            names = ["board-large", "board-updated"]
        else:
            names = ["board-empty", "board-updated"]
        if platform == "ios":
            names += [
                "assigned-updated",
                "board-offline",
                "assigned-offline",
                "projects-offline",
            ]
            if dataset == "standard":
                names += [
                    "board-reconnected",
                    "board-resumed",
                    "board-landscape",
                    "inbox-online",
                    "inbox-offline",
                ]
        elif dataset == "standard":
            names += ["projects-pulled", "board-pulled"]
    elif scenario in SHARED:
        names = SHARED[scenario]
    elif platform == "ios" and scenario in IOS:
        names = IOS[scenario]
    else:
        raise ValueError(f"No screenshot contract for {platform}/{scenario}")
    return tuple(name + ".png" for name in names)


def require_fresh(expected_names, extracted):
    missing = set(expected_names).difference(extracted)
    if missing:
        raise RuntimeError(
            "Missing new device screenshots: " + ", ".join(sorted(missing))
        )


def android_failed_frames(stdout):
    """Only stack frame locations, never an exception message or a UI hierarchy."""
    import re

    frames = re.findall(r"\b[A-Za-z][A-Za-z0-9_]*\.kt:\d+", stdout)
    local = [
        f
        for f in frames
        if f.startswith(("TaktApi.kt:", "Workspace.kt:")) or "Test.kt:" in f
    ]
    return ", ".join(dict.fromkeys(local[:6] + frames[:4]))


def ios_failure_kind(message):
    """Report a known XCTest operation only, never values or launch arguments."""
    import re

    match = re.search(
        r"\b(XCT(?:Assert(?:True|False|NotEqual|Equal|Nil|NotNil|ThrowsError)?|Unwrap|Fail))\b",
        message or "",
    )
    return match[1] if match else "XCTest"
