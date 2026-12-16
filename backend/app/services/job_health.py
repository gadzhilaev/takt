"""In-process heartbeat for worker loops; no endpoint exposes customer data."""

import time

_ticks: dict[str, tuple[float, int, int]] = {}


def tick(name: str, interval: int, failed: bool = False) -> None:
    failures = _ticks.get(name, (0, 0, 0))[2] + 1 if failed else 0
    _ticks[name] = (time.monotonic(), interval, failures)


def stalled() -> list[str]:
    now = time.monotonic()
    return [
        name
        for name, (last, interval, failures) in _ticks.items()
        if now - last > max(120, interval * 3) or failures >= 3
    ]
