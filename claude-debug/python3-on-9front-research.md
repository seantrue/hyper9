# Python 3 on Plan 9, 9front and h9

Researched 2026-12-27. Web sources are linked at the end. Items marked "not checked" were not verified beyond a search summary or a README.

## Summary

- Under h9, Python 3 already works today as a Linux binary: Alpine's CPython 3.12.16 runs in the Linux personality and is covered by `tests/workloads/python-*.sh` and `pip-version.sh`.
- There is exactly one native Python 3 for 9front that I could find: **python9**, CPython 3.11.14 built with kencc and APE for amd64, in the `Alino/agent9` repository. It is single-threaded, has no `ssl`, and was written with heavy AI help.
- Every older native port is Python 2: the Python 2 tree 9front shipped until mid-2021, and Jeff Sickel's 2.7.5 port from 2013.
- Other routes (a pure-Go interpreter, CPython compiled to WASI, MicroPython) are possible in principle, but I found no one running any of them on Plan 9.

## Options compared

| Option | Python version | Native 9front binary | Architectures | State |
|---|---|---|---|---|
| Linux CPython under h9's Linux personality | 3.12.16 (Alpine 3.22 pin) | No (ELF) | arm64, amd64, 386 | Works; in h9's workload tests |
| python9 (`Alino/agent9`) | 3.11.14 | Yes | amd64 only | Works for a core subset; single-threaded, no `ssl` |
| 9front's old in-tree Python | 2.x | Yes | several | Removed from 9front in June-July 2021 |
| Jeff Sickel's CPython port | 2.7.5 | Yes | 386, amd64 | 2013-2014, dormant; no Python 3 branch found |
| orochi (pure Go) | 3.14 | Yes, if it builds for `GOOS=plan9` | Go's Plan 9 targets | Not tried on Plan 9 by anyone I found |
| gpython (pure Go) | 3.4 | Same condition | Go's Plan 9 targets | Few modules; old language level |
| CPython as WASI on a Go wasm runtime | current CPython | Runtime yes, Python no | Go's Plan 9 targets | Ricket (wazero for Plan 9) last pushed 2023; Python on it not shown |
| MicroPython | 3.x subset | Would need a new port | none | No Plan 9 port found; build expects gcc or clang |

## Linux CPython under h9

This is what the repository already does. `scripts/pins.sh` pins `python3-3.12.16-r0.apk`, and the workload tests run `print`, the C modules (`json`, `sqlite3`, `hashlib`, `zlib`, `re`), subprocess, threads and pip. The Linux process is a process of the same h9 kernel, with the 9front root at `/9`, so a 9front `rc` and a Linux `python3` can share one machine and pipe to each other.

What it does not give is a Plan 9 a.out: Python sees the Linux view and Linux system calls, not `dial(2)` or Plan 9 namespaces directly.

## python9: native CPython 3.11.14

Source: `python9/` in <https://github.com/Alino/agent9>, read from its READMEs and commit titles. I did not download or run it.

- **Build:** kencc (`6c`/`6l`) through APE's `pcc`, with a hand-written build because `configure` does not work on APE. One patch file (`python9/port/plan9/patches/plan9-cpython.patch`), a hand-written `pyconfig.h`, and a shim directory (`ape-shim/`) that adds `wchar` support and a vendored fdlibm, because APE's libm was not precise enough.
- **Patches cover:** compound literals, GNU variadic macros, `Py_UNREACHABLE`, NaN and signed-zero handling, and data-model fixes (the README says Plan 9 amd64 is not LP64).
- **Works:** the interpreter, the pure-Python standard library, and 23 C extension modules according to a June 2026 commit title. A July 2026 commit title says pip works after `mmap` was added.
- **Missing:** threads (it uses CPython's pthread stub; a `threads(2)` backend is listed as later), `ssl`, and anything needing a C or Rust toolchain (numpy, cryptography, pydantic-core). `_socket` compiles but networking is outside its tested claim. I found no statement on `ctypes`, `sqlite3` or `venv`.
- **Tests:** 6120 of 6120 on a 39-module "core" batch of CPython's own `Lib/test`, compared with host 3.11.14. That is self-reported and is not the full suite; a commit title cites 99.72% on a wider batch, which I did not open.
- **Install:** a prebuilt tarball through the repository's `pac9 install python9`. I found no tarball URL and no step-by-step source build for stock 9front.
- **Project:** MIT, 29 stars, last python9 commit seen 2026-07-17, commits co-authored by Claude. An earlier search summary said the port used `dial(2)`, libsec TLS and native threads; the READMEs contradict that, and I have gone with the READMEs.
- **Version:** 3.11 was chosen as the lowest version its target workload allowed.

One comment on python.org's forum (July 2026) is sceptical of the code volume because of the AI authorship. That is an opinion; nobody there measured it.

## Python 2 ports (for history)

- 9front carried a Python 2 tree under `/sys/src/cmd/python`, mainly to run Mercurial. It was moved out in June 2021 ("python, hg: tow outside the environment") and the licence notices followed on 2021-07-15. A search summary says both can still be installed from a "snakeoil" repository; I could not open 9front's FQA or wiki to confirm (both returned HTTP 402).
- Jeff Sickel ported CPython 2.7.5 and Mercurial 2.6.2 for 386 and amd64 in 2013, in a fork at `bitbucket.org/jas/cpython`, because CPython upstream no longer took minor-OS ports. A 9fans thread asking for Python 3 got "the 2.7 port is close" as the answer.
- The local 9front root from `zig build mkroot` (release 11952) has `pcc` and APE libraries for arm64 and no Python.

## Routes nobody has finished

- **Pure Go.** Go has a Plan 9 port, which its wiki calls experimental. `orochi` claims Python 3.14 in pure Go as one self-contained binary; `gpython` is Python 3.4 with a handful of modules. Neither says anything about Plan 9, so whether they build there is unknown.
- **WASI.** wazero's interpreter mode has no OS-specific code, and Ricket packages wazero for 9front, but it was last pushed in September 2023 and I found no report of CPython's WASI build running on it. `goccy/go-python` (CPython compiled to wasm, then translated to Go) is a related idea that needs Go 1.25 or later. Expect interpreter-on-interpreter speed.
- **MicroPython.** Suggested in the python.org thread. Its Unix port wants gcc or clang and GNU make, and no Plan 9 port turned up. It is also a language subset without CPython's library ecosystem.
- **A fresh CPython port.** A March 2026 python.org thread asks about porting CPython to Plan 9 on arm64 and then RISC-V. The replies point to the devguide's porting page (described there as out of date) and say the effort depends on how Unix-like the target is. No one reported a result.

## What this means for h9

- For running Python programs, the Linux personality is the answer and is already tested.
- python9 is the only candidate for a native 9front Python 3. It is amd64 only, so on an arm64 host it would run on h9's own x86 CPU instead of the hypervisor. It would make a demanding 9front-ABI workload (APE, a large binary, heavy file access), and nobody has run it under h9 as far as I know.
- No arm64 9front Python 3 exists. Getting one means porting python9's patches to `7c`, which nobody has published.

## Sources

- [Alino/agent9 (python9)](https://github.com/Alino/agent9)
- [python.org thread: porting CPython to a new Unix-like OS](https://discuss.python.org/t/port-python-cpython-to-a-new-unix-like-operating-system/106442)
- [9front commit: legal, remove references to python and mercurial](https://git.9front.org/plan9front/9front/ad9d849f3948a977f8247772a23228d09d98ae8d/commit.html)
- [9fans: Python v2.7.5 and Mercurial 2.6.2](https://www.mail-archive.com/9fans@9fans.net/msg28297.html)
- [python-dev: new Plan 9 port of v2.7.5](https://mail.python.org/pipermail/python-dev/2013-June/126806.html)
- [IWP9 slides: CPython, Constricting the Great Ape](http://iwp9.org/8e/cpython.pdf)
- [9fans: Python3 for Plan9](https://groups.google.com/g/comp.os.plan9/c/JyTRJkP9MvQ)
- [Go wiki: Go on Plan 9](https://go.dev/wiki/Plan9)
- [orochi](https://pkg.go.dev/github.com/i2y/orochi)
- [gpython](https://github.com/go-python/gpython)
- [goccy/go-python](https://pkg.go.dev/github.com/goccy/go-python)
- [Ricket](https://github.com/SlashScreen/ricket)
- [npe, Native Porting Environment for 9front](https://git.sr.ht/~ft/npe)
- [MicroPython Unix port README](https://docs.circuitpython.org/en/latest/ports/unix/README.html)
- [9front FQA Appendix L, Languages](https://fqa.9front.org/appendixl.html) (could not be fetched)
