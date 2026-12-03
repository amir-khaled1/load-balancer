#!/usr/bin/env python3
"""
colorize_logs.py - Colorize nginx-style / lb_telemetry logs for terminal viewing.

Usage:
    python3 colorize_logs.py input.log
    cat input.log | python3 colorize_logs.py
    tail -f app.log | python3 colorize_logs.py
"""

import re
import sys

# --- ANSI codes ------------------------------------------------------------
RESET   = "\033[0m"
BOLD    = "\033[1m"
DIM     = "\033[2m"

FG_RED     = "\033[31m"
FG_GREEN   = "\033[32m"
FG_YELLOW  = "\033[33m"
FG_BLUE    = "\033[34m"
FG_MAGENTA = "\033[35m"
FG_CYAN    = "\033[36m"
FG_WHITE   = "\033[37m"
FG_GRAY    = "\033[90m"

BG_RED     = "\033[41m"
BG_YELLOW  = "\033[43m"
BG_GREEN   = "\033[42m"
BG_BLUE    = "\033[44m"

# --- Regexes ---------------------------------------------------------------
RE_TS = re.compile(r"^(?P<ts>\d{2}:\d{2}:\d{2})")
RE_TAG = re.compile(r"\[(?P<tag>[A-Z]+)\]")

RE_REJECT = re.compile(
    r"^(?P<ts>\d{2}:\d{2}:\d{2})\s+"
    r"\[(?P<tag>[A-Z]+)\]\s+"
    r"(?P<method>\w+)\s+(?P<path>\S+)\s+"
    r"\(n=(?P<n>[\d.]+)\)\s+"
    r"status=(?P<status>\d+)\s+"
    r"cost=(?P<cost>[\d.]+)ms\s+"
    r">\s+thresh=(?P<thresh>[\d.]+)ms\s+"
    r"\(total=(?P<total>\d+)\)"
)

RE_ROUTE = re.compile(
    r"^(?P<ts>\d{2}:\d{2}:\d{2})\s+"
    r"\[(?P<tag>[A-Z]+)\]\s+"
    r"(?P<method>\w+)\s+(?P<path>\S+)\s+"
    r"\(n=(?P<n>[\d.]+)\)\s+"
    r"->\s+backend\[(?P<backend>\d+)\]\s+"
    r"\((?P<addr>[\d.:]+)\)\s+"
    r"cost=(?P<cost>[\d.]+)ms\s+"
    r"inflight=(?P<inflight>\d+)"
)

RE_MODEL = re.compile(
    r"^(?P<ts>\d{2}:\d{2}:\d{2})\s+"
    r"\[(?P<tag>[A-Z]+)\]\s+"
    r"backend\[(?P<backend>\d+)\]\s+"
    r"\((?P<addr>[\d.:]+)\)\s+"
    r"done=(?P<done>\d+)\s+"
    r"healthy=(?P<healthy>\d+)\s+"
    r"cov=(?P<cov>[\d.]+)\s+"
    r"alpha=(?P<alpha>[\d.]+)ms\s+"
    r"beta=(?P<beta>[\d.]+)\s+"
    r"inflight=(?P<inflight>\d+)"
)

# 16:09:31 [THRESHOLD] DOWN 10.50ms -> 10.00ms (min_flight=1 window_rejects=0)
RE_THRESHOLD = re.compile(
    r"^(?P<ts>\d{2}:\d{2}:\d{2})\s+"
    r"\[(?P<tag>[A-Z]+)\]\s+"
    r"(?P<direction>UP|DOWN)\s+"
    r"(?P<old>[\d.]+)ms\s+->\s+(?P<new>[\d.]+)ms\s+"
    r"\((?P<detail>.*)\)"
)

RE_NGINX = re.compile(
    r"^(?P<ts>\d{2}:\d{2}:\d{2})\s+"
    r"\[(?P<tag>[A-Z]+)\]\s+"
    r"(?P<svc>\S+)\s+\|\s+"
    r"(?P<date>\d{4}/\d{2}/\d{2})\s+(?P<time>\d{2}:\d{2}:\d{2})\s+"
    r"\[(?P<level>\w+)\]\s+"
    r"(?P<rest>.*)$"
)

RE_GENERIC = re.compile(
    r"^(?P<date>\d{4}-\d{2}-\d{2})\s+(?P<time>\d{2}:\d{2}:\d{2})\s+"
    r"\[(?P<level>[A-Z]+)\]\s+(?P<msg>.*)$"
)


# --- Color helpers ---------------------------------------------------------

def colorize(line: str) -> str:
    line = line.rstrip("\n")

    # 1) REJECT
    m = RE_REJECT.match(line)
    if m:
        g = m.groupdict()
        status_color = BG_RED if g["status"].startswith("5") else BG_YELLOW
        return (
            f"{DIM}{g['ts']}{RESET} "
            f"{BOLD}{FG_RED}[{g['tag']}]{RESET}   "
            f"{FG_CYAN}{g['method']}{RESET} {FG_WHITE}{g['path']}{RESET} "
            f"{DIM}(n={g['n']}){RESET} "
            f"{status_color}status={g['status']}{RESET} "
            f"{FG_YELLOW}cost={g['cost']}ms{RESET} "
            f"{FG_RED}> thresh={g['thresh']}ms{RESET} "
            f"{DIM}(total={g['total']}){RESET}"
        )

    # 2) ROUTE
    m = RE_ROUTE.match(line)
    if m:
        g = m.groupdict()
        return (
            f"{DIM}{g['ts']}{RESET} "
            f"{BOLD}{FG_GREEN}[{g['tag']}]{RESET}    "
            f"{FG_CYAN}{g['method']}{RESET} {FG_WHITE}{g['path']}{RESET} "
            f"{DIM}(n={g['n']}){RESET} "
            f"{FG_GRAY}->{RESET} "
            f"{FG_BLUE}backend[{g['backend']}]{RESET} "
            f"{DIM}({g['addr']}){RESET} "
            f"{FG_GREEN}cost={g['cost']}ms{RESET} "
            f"{DIM}inflight={g['inflight']}{RESET}"
        )

    # 3) MODEL
    m = RE_MODEL.match(line)
    if m:
        g = m.groupdict()
        return (
            f"{DIM}{g['ts']}{RESET} "
            f"{BOLD}{FG_MAGENTA}[{g['tag']}]{RESET}    "
            f"{FG_BLUE}backend[{g['backend']}]{RESET} "
            f"{DIM}({g['addr']}){RESET} "
            f"done={FG_GREEN}{g['done']}{RESET} "
            f"healthy={FG_GREEN}{g['healthy']}{RESET} "
            f"cov={FG_CYAN}{g['cov']}{RESET} "
            f"alpha={FG_YELLOW}{g['alpha']}ms{RESET} "
            f"beta={FG_YELLOW}{g['beta']}{RESET} "
            f"{DIM}inflight={g['inflight']}{RESET}"
        )

    # 4) THRESHOLD (important - make it loud)
    m = RE_THRESHOLD.match(line)
    if m:
        g = m.groupdict()
        old = float(g["old"])
        new = float(g["new"])
        delta = new - old
        delta_str = f"{delta:+.2f}ms"

        # Direction: UP is "bad" (more load), DOWN is "good" (recovering)
        if g["direction"] == "UP":
            dir_fg, dir_bg = FG_WHITE, BG_RED
            delta_fg = FG_RED
        else:  # DOWN
            dir_fg, dir_bg = FG_WHITE, BG_GREEN
            delta_fg = FG_GREEN

        # Color the trailing detail: highlight window_rejects if nonzero
        detail = g["detail"]
        wr_match = re.search(r"window_rejects=(\d+)", detail)
        if wr_match:
            wr = int(wr_match.group(1))
            wr_color = FG_RED if wr > 0 else FG_GREEN
            detail = detail.replace(
                f"window_rejects={wr}",
                f"window_rejects={wr_color}{wr}{RESET}",
            )
        mf_match = re.search(r"min_flight=(\d+)", detail)
        if mf_match:
            mf = mf_match.group(1)
            detail = detail.replace(
                f"min_flight={mf}",
                f"min_flight={FG_CYAN}{mf}{RESET}",
            )

        return (
            f"{DIM}{g['ts']}{RESET} "
            f"{BOLD}{FG_YELLOW}[{g['tag']}]{RESET} "
            f"{BOLD}{dir_bg}{dir_fg} {g['direction']} {RESET} "
            f"{DIM}{g['old']}ms{RESET} "
            f"{FG_GRAY}->{RESET} "
            f"{BOLD}{FG_WHITE}{g['new']}ms{RESET} "
            f"{delta_fg}({delta_str}){RESET} "
            f"{DIM}({detail}){RESET}"
        )

    # 5) nginx notice
    m = RE_NGINX.match(line)
    if m:
        g = m.groupdict()
        level_color = {
            "notice": FG_CYAN,
            "warn":   FG_YELLOW,
            "error":  FG_RED,
            "crit":   BG_RED,
        }.get(g["level"].lower(), FG_WHITE)
        return (
            f"{DIM}{g['ts']}{RESET} "
            f"{BOLD}{FG_BLUE}[{g['tag']}]{RESET}    "
            f"{FG_GRAY}{g['svc']}{RESET} \u2502 "
            f"{DIM}{g['date']} {g['time']}{RESET} "
            f"{level_color}[{g['level']}]{RESET} "
            f"{FG_WHITE}{g['rest']}{RESET}"
        )

    # 6) Generic "date time [LEVEL] msg"
    m = RE_GENERIC.match(line)
    if m:
        g = m.groupdict()
        level_color = {
            "INFO":  FG_GREEN,
            "WARN":  FG_YELLOW,
            "ERROR": FG_RED,
            "DEBUG": FG_MAGENTA,
        }.get(g["level"], FG_WHITE)
        return (
            f"{DIM}{g['date']} {g['time']}{RESET} "
            f"{BOLD}{level_color}[{g['level']}]{RESET} "
            f"{g['msg']}"
        )

    # 7) Fallback: just dim the timestamp if it exists, else print as-is
    m = RE_TS.match(line)
    if m:
        return f"{DIM}{m.group('ts')}{RESET}" + line[m.end():]
    return line


def main() -> None:
    src = open(sys.argv[1], "r", encoding="utf-8") if len(sys.argv) > 1 else sys.stdin
    try:
        for line in src:
            sys.stdout.write(colorize(line) + "\n")
    finally:
        if src is not sys.stdin:
            src.close()


if __name__ == "__main__":
    main()