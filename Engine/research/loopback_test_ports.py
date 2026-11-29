"""Local research harness port selection, not a production allocator.

Avoid ephemeral ports: on macOS, bind(port=0) followed by rebind and
adjacent-port probes can repeatedly select unsuitable groups. Never reuse a
selected group within a run, including groups with inactive peer slots.
"""
from contextlib import ExitStack
import random
import socket

# Outside the normal macOS/Linux ephemeral ranges and Spyder devnet ports.
# Every candidate is still explicitly checked (OS ranges are configurable).
GROUPS = tuple(range(18000, 25000, 4))
_used: set[int] = set()


def allocate_group() -> int:
    candidates = [base for base in GROUPS if base not in _used]
    random.SystemRandom().shuffle(candidates)
    last_error = None
    for base in candidates:
        try:
            with ExitStack() as stack:
                for port in range(base, base + 4):
                    sock = stack.enter_context(socket.socket(socket.AF_INET, socket.SOCK_STREAM))
                    # Do not use SO_REUSEADDR/PORT: avoid incompatible live or TIME_WAIT ports.
                    sock.bind(('127.0.0.1', port))
                _used.add(base)
                return base
        except OSError as exc:
            last_error = exc
    raise RuntimeError('no unused group of four loopback research ports in 18000..24999') from last_error


def require_no_quorum_exit(index: int, returncode: int, out: str, err: str) -> None:
    """A crash or bind error is not evidence that quorum checks worked."""
    started = f'SPIDER_BFT_PHASE2_RESEARCH validator={index} on localhost only'
    deadline = f'no signed Phase-2 precommit quorum before research deadline: validator={index},'
    if (returncode != 1 or started not in out or deadline not in err
            or 'CERTIFIED_LEDGER_COMMIT' in out):
        raise AssertionError(f'validator {index} did not reach expected no-quorum deadline: '
                             f'rc={returncode}; stdout={out[-1400:]}; stderr={err[-1400:]}')
