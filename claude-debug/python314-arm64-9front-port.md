# CPython 3.14 for 9front/arm64 under h9: port trial

Date: 2026-12-28

## Result

CPython 3.14.11 builds as a static Plan 9 arm64 executable and runs natively under h9 on the Mac's hypervisor (no emulation). It was built with host clang against an arm64 port of agent9's "cc9" C runtime (Route 1 from the earlier discussion).

CPython's own regression suite, one h9 machine per test file:

| Measure | Run 1 | Run 4 | Run 6 (signals over notes) | Run 8 (subprocess fixes, modules added) | Run 10 | Run 13 (failing tests fixed) | Run 18 (second pass, with h9 changes) | Run 21 (h9 and runtime bugs fixed) |
|---|---|---|---|---|---|---|---|---|
| Test files passing | 261 | 336 | 339 | 345 | 379 | 386 | 403 | 406 |
| Test files failing | 80 | 61 | 63 | 72 | 46 | 42 | 25 | 25 |
| Test files timing out | 54 | 7 | 6 | 8 | 5 | 0 | 0 | 0 |
| Test files crashing | 4 | 4 | 0 | 0 | 0 | 2 | 2 | 0 |
| Test files skipped or with no tests | 140 | 131 | 131 | 114 | 109 | 109 | 109 | 108 |
| Individual tests run | not counted | 40,030 | 41,000 | 42,404 | 43,730 | 44,716 | 45,488 | 45,682 |
| Individual test failures | not counted | 167 | 160 | 163 | 65 | 71 | 26 | 39 |
| Individual tests skipped | not counted | 3,366 | 3,505 | 2,715 | 2,956 | 3,448 | 3,591 | 3,633 |
| Failing tests listed from the logs (failures and errors) | not counted | not counted | not counted | 483 | 265 | 271 | 90 | 102 |

The suite has 539 test files. In run 1 my driver addressed 116 package sub-tests (such as `test_asyncio.test_events`) by a wrong name: 16 of that run's failures and 68 of its skips come from that, not from the build. All four crashes of run 4 are one h9 gap (the `alarm` system call, below).

Run 6 was taken after signals were rebuilt on notes (next section but one). The "individual tests run" row is summed from the per-file summaries, which leave out files that timed out or crashed. Earlier versions of this report gave lower figures for runs 6 to 13 (30,352, 31,756, 33,082 and 34,068): my tally read a count such as `1,369` as 1. The row above is recounted from the saved results.

Run 8 was taken after the subprocess hangs were fixed and ten modules were added (two sections below). Against run 6:

- `test_subprocess` and `test_asyncio.test_subprocess` no longer time out: 353 tests with 8 failures, and 88 tests with 2.
- Newly passing: `test_ctypes`, `test_lzma`, `test_termios`, `test_tty`, `test_grp`, `test_ioctl`, `test_stable_abi_ctypes`, `test_multiprocessing_fork.test_manager`, `test_multiprocessing_fork.test_threads`, `test_multiprocessing_main_handling` (all skipped before), and `test_regrtest`, `test_urllib2_localnet`, `test_webbrowser`, `test_asyncio.test_unix_events`, `test_concurrent_futures.test_thread_pool` (failing before).
- Eight files that passed now fail or time out. In each, tests that were skipped for want of `ssl` or `multiprocessing` now run, and some of those fail: five `test_concurrent_futures` files ask for the `spawn` start method by name (`ValueError`), `test_concurrent_futures.test_process_pool` hangs in `test_broken_process_pool_traceback`, and `test_asyncio.test_ssl`, `test_sslproto` and `test_sendfile` have 1, 2 and 1 failing TLS tests. 
- Comparing the two runs' logs test by test, two tests that passed in run 6 fail in run 8: `test_shutil` `test_make_archive_owner_group` (the `grp` module now imports, but there is no group database) and `test_socket` `test_sendmsg_reentrant_ancillary_mutation` (it uses `SCM_RIGHTS`, which the build no longer advertises). The comparison is approximate for the dozen files I re-ran between the two runs, whose run 6 logs were overwritten.
- New timeouts: `test_ssl` (below), `test_multiprocessing_fork.test_processes` (129 tests pass, 43 fail, then it runs out of time), `test_multiprocessing_fork.test_misc` (`test_large_pool` starts 200 workers and exceeds h9's default 1 GB).

Runs 9 to 13 were taken while fixing failing tests (see "Failing tests fixed"). Against run 8, run 13 has 41 more files passing and none that passed then failing now. The "individual test failures" row is the driver's count, which leaves out errors and files that did not finish; the last row counts every failing test in the logs and is the better measure. Of run 13's 271, 118 are one h9 gap (UDP without the `headers` control: every `sendto`/`recvfrom` test fails with `EIO`). Run 13 lists more failures than run 10 because `test_socket` timed out in run 10 and listed nothing; it now runs to the end and accounts for 108 of them (mostly the UDP tests). `test_ftplib` and `test_concurrent_futures.test_process_pool` also timed out in run 10. The two crashes are `test_large_pool` in the two `test_misc` files: h9 stops with `HypervisorFailed` (see "h9 gaps found"); in run 8 the same test ran out of guest memory.

Runs 14 to 18 were a second pass over the failures ("Failing tests fixed, second pass"). Run 18 is on the final build, with the four h9 changes listed under "h9 changes made". Against run 13:

- 17 more files pass and none that passed fails: `test_subprocess`, `test_popen`, `test_asyncio.test_subprocess`, `test_asyncio.test_base_events`, `test_asyncio.test_sock_lowlevel`, `test_asyncio.test_sendfile`, `test_asyncio.test_sslproto`, `test_httpservers`, `test_signal`, `test_faulthandler`, `test_logging`, `test_resource`, `test_locale`, `test_cmd_line`, `test_capi`, `test_support`, `test_pydoc.test_pydoc`.
- Failing tests listed went from 271 to 90. `test_socket` went from 108 to 1, `test_asyncio.test_events` from 26 to 4, `test_ssl` from 6 to 1.
- `test_tarfile` used to fail at import; it now runs 772 tests and 3 fail (no hard links or symlinks).
- Runs 17 and 18 agree file for file. Two tests failed in some of runs 14 to 17 and not others before their causes were fixed (`test_timeout_rounding`, a TLS `sendfile` test).

Runs 19 to 21 were taken after the open h9 gaps and runtime shortcomings were fixed ("h9 and runtime bugs fixed"). Run 21 is on the final h9 and runtime, with 4 GB per machine. Against run 18:

- `test_wsgiref`, `test_io` and `test_largefile` now pass (the last was skipped: `/tmp` could not hold a file over 1 GB). No file that passed fails.
- The two `test_misc` files no longer crash. They run to the end, 89 tests each, and 8 fail in each; these 16 are why the list of failing tests grew from 90 to 102. The 4 tests fixed are the two `test_large_file_ops`, `test_interrupted_write` and `test_readinto_non_blocking`.
- Run 19 showed four regressions from the fixes themselves, all since fixed: `mmap` of a 2 GB file killed the process, a connection was not yet visible to a listener in the same process (two asyncio tests), and in run 20 a non-blocking pipe read could miss data still in transit (two `test_io` tests, intermittent).

The repository's benchmark (`tools/workloads/bench.py`) takes 0.31 s on this build, 6.45 s on the amd64 python9 release under h9's emulator, and 0.14 s on host CPython.

## What is in the build

- Toolchain: Homebrew clang 21.1.8 targeting `aarch64-unknown-none`, linked with `zig ld.lld`, converted to a Plan 9 a.out by agent9's `elf2aout.py` (extended for arm64).
- `long double` is IEEE double (`-Xclang -mlong-double-64`), so no quad-precision helpers are needed.
- Math library: openlibm 0.8.7, built with `-ffp-contract=off`. Results are within 1–2 ulp of macOS libm on the functions sampled.
- 94 built-in modules, including `_socket`, `select`, `_asyncio`, `_sqlite3` (SQLite 3.46.1), `zlib`, `pyexpat`, `_elementtree`, the HACL hash modules, `mmap`, `_posixsubprocess`, `_interpreters`, the CJK codecs, `resource`, `fcntl`, `pwd`, `_locale`, and CPython's test-support modules. Added after run 6 (see "Modules added"): `_ssl`, `_hashlib`, `_ctypes`, `_decimal`, `_bz2`, `_lzma`, `termios`, `grp`, `_multiprocessing`. Added after run 8: `_remote_debugging` (it builds; reading another process is unsupported). `_posixshmem` was built for run 8 and taken out again: without named shared segments `shm_open` cannot work, and its presence only turned skips into failures.
- pip works (`python -m ensurepip`, then `python -m pip install ...` over HTTPS).
- Not built: `readline`, `_curses`, `_tkinter`, `_dbm`/`_gdbm`, `_uuid`, `_zstd`.
- The executable is 14.3 MB (9.8 MB before the added modules).

## Runtime bugs found and fixed

All of these are in agent9's cc9 runtime (or my arm64 layer) and were found by running Python. Most would affect the amd64 python9 release too.

| Area | Bug | Fix |
|---|---|---|
| fork | A lock held by another thread at fork time stayed held in the child for ever (subprocess children hung in `close`) | `fork` holds the fd-table, socket-table and heap locks across the rfork |
| fork | The child closed its own stdin, or a pipe end, through stale poll-table entries (`EBADF` from subprocess) | Table entries are initialised and cleared atomically |
| fork | A fork from a non-main thread lost the thread's identity (CPython aborted in `PyOS_AfterFork_Child`) | The child keeps the forking thread's slot |
| wait | Only the forking thread could collect a child's status; `waitpid` from another thread failed or hung | One helper thread performs every fork and every await; the child resumes on the caller's stack |
| exit | `return n` from `main` reached the parent as a signal death | The code travels in the exit string, as `exit()` already did |
| pipes | A write to a closed pipe gave `EIO`/`ECONNRESET` | `EPIPE` |
| poll | A listening socket was always reported readable, so the next `accept` blocked for ever (every `socketserver` and asyncio server) | Polled listeners get an acceptor thread; non-blocking `accept` returns `EAGAIN` |
| sockets | `getsockname` on an IPv4 listener returned a truncated IPv6 address | IPv4 sockets get IPv4 addresses |
| sockets | Closing a polled socket left the connection open (peer never saw EOF) | The connection is torn down on close |
| sockets | `shutdown(SHUT_WR)` could not half-close on h9 | Uses h9's `shutdown wr` control, falling back to 9front's `hangup` |
| sockets | 64-socket table (`EMFILE`); `getsockopt(SO_REUSEADDR)` refused; `socketpair` sockets unusable | Table of 1024; options read back; socketpair registered as sockets |
| cwd | The working directory is per-thread on Plan 9, so `chdir` did not reach other threads or forked children | Process-wide in the port layer |
| printf | `%zd`/`%zu` printed the low 32 bits | Read as 64-bit |
| strftime | Output cut at 127 characters without error; no `%Z`/`%z` | Returns 0 on overflow; `%Z` is `UTC` |
| utime | A null times argument returned success without acting, so `Path.touch()` never created a file | Sets the time to now, and fails for a missing file |
| errno | Closed descriptors gave `EIO`; over-long names gave `ENOENT` | `EBADF`; `ENAMETOOLONG` |
| fma | openlibm's software `fma` returned `+0` where IEEE requires `-0` | Hardware `fmadd` |
| sqlite | Every file database failed "database is locked" (the runtime refused fcntl locks) | First SQLite's `unix-none` VFS (no locking); since run 9 the runtime has file locks and SQLite uses its normal `unix` VFS (see "Failing tests fixed") |

## Signals over notes

After run 4, POSIX signals were rebuilt in the runtime on top of Plan 9 notes. No h9 source was changed.

| Piece | How it works |
|---|---|
| Sending | `kill`, `raise` and `pthread_kill` write a note to `/proc/<pid>/note`. Names follow APE: `hangup`, `interrupt`, `quit`, `kill`, `usr1`, `usr2`, `alarm`, `term`, `child`; any other signal is `signal <n>`. SIGKILL, SIGSTOP and SIGCONT go to the `ctl` file. |
| Receiving | The note handler turns the note back into a signal number and applies the calling thread's mask, the registered action, or the POSIX default. |
| Default action | The process exits with the signal's note as its status, and `waitpid` in the parent turns that back into `WIFSIGNALED`/`WTERMSIG` (so `returncode == -SIGTERM`). |
| Timers | `alarm`, `setitimer` and `getitimer` are served by one timer thread that sleeps to the next deadline and posts the note. The kernel's `alarm` call is not used. `ITIMER_VIRTUAL` and `ITIMER_PROF` count elapsed time, not CPU time. |
| Masks and waits | `sigprocmask`/`pthread_sigmask` are per thread; blocked signals are held pending and delivered on unblock. `sigpending`, `sigwait`, `sigwaitinfo`, `sigtimedwait`, `sigsuspend`, `pause` and `siginterrupt` are implemented. |
| Interrupted calls | Sleeps, `poll`/`select`, condition and semaphore waits, `accept`, `waitpid`, and blocking reads and writes return `EINTR` when a signal handler ran. A note that runs no handler resumes the wait. The runtime's own locks retry, so a note cannot make a lock look acquired. |

Bugs this exposed and fixed:

| Bug | Fix |
|---|---|
| `getpid()` returned a different pid in each thread (`_tos` is per proc) | It returns the main proc's pid everywhere; the per-proc pid is kept for internal bookkeeping |
| The recorded main pid was the parent's after `fork` | Refreshed in the child |
| A pipe write cut short by a signal was reported as `EPIPE`: 9front posts the closed-pipe note for any failed pipe write, and a trace call replaced the error string before it was read | The error is read first, and `interrupted` stays `EINTR` |
| A pipe read returned one write's worth of data | After a short read the rest of what is queued (the pipe's stat length) is taken too |
| A small non-blocking write was still in the writer thread's ring when `write` returned | `write` waits up to 3 ms for the ring to empty |
| `close` waited for ever to flush a ring whose peer never reads | It gives up after one second without progress |
| `strsignal` returned `signal N` | Conventional names |

Limits that remain:

- A handler runs inside the note handler, so a handler that leaves by `longjmp` disables further notes for that proc (CPython's handlers return).
- A process signal goes to the main thread. If the main thread has it blocked it stays pending until some thread unblocks or waits for it; it is not redirected to another thread that has it unblocked.
- A proc holds at most five undelivered notes; a sixth `kill` fails with `EAGAIN`.
- Restarting interrupted calls (`SA_RESTART`, `siginterrupt(sig, False)`) is not available.
- Sending a default-ignored signal (SIGCHLD, SIGWINCH) to a native Plan 9 program kills it, because an unhandled note is fatal there.
- A C program with SIGPIPE at its default dies if a signal interrupts its pipe write, because of the closed-pipe note mentioned above. CPython ignores SIGPIPE.
- The amd64 build needs the same rename of the `semacquire` stub as `n9syscall_arm64.s` (not done; only arm64 was built).

Checks: `py9-signal.py` (32 checks, all pass), `py9-sigwrite.py`, `py9-fork4.py`, `py9-sigkill.py`. In the suite, `test_selectors`, `test_concurrent_futures.test_shutdown` and `test_threadsignals` now pass, `test_signal` runs 57 tests with 1 failure (it timed out before), `test_faulthandler` runs 48 with 1 failure (it timed out before), and `test_io` runs to the end (685 tests). `test_asyncio.test_streams` gives 1 to 4 failures from run to run, as it did before the change.

## Subprocess hangs fixed

After run 6, `test_subprocess` and `test_asyncio.test_subprocess` no longer hang. Each hang was a runtime bug:

| Hang | Cause | Fix |
|---|---|---|
| `communicate()` with about 1 MB each way | `poll` always reported a blocking pipe writable, so Python wrote without reading and both sides filled up | A pipe polled for writing has its writes sent through the writer thread's ring, and `POLLOUT` reports the ring's free space |
| asyncio `communicate()` never saw the child exit | Closing a pipe's write end left the poll layer's reader thread holding its private duplicate, so the child never got end-of-file | `close` wakes that thread with a note so the duplicate closes |
| `terminate()` right after `Popen` lost the signal | Plan 9's `exec` discards notes that are pending, and the child was still between `fork` and `exec` | The child marks itself in `/proc/<pid>/args` while it execs; `kill` waits (up to half a second) for the mark to clear before posting |
| `kill()` of a child whose grandchild holds the pipes | The forced kill ended only the child's main proc; its threads lived on, holding its descriptors | SIGKILL goes first as a `kill` note, which the main proc's handler answers by ending its threads; the forced kill follows if the proc is still there 50 ms later |

Also fixed while there:

| Bug | Fix |
|---|---|
| A failed `exec` reported nothing, or the wrong error, to the parent: the runtime had already closed the close-on-exec descriptors, including subprocess's error pipe | `execve` checks that the file exists and is not a directory before it gives anything up |
| `chdir` failed without setting `errno` | It sets it |
| `/bin/sh` does not exist on Plan 9, so `shell=True` ran nothing | `execve` of `/bin/sh` runs APE's `/bin/ape/sh` when there is no `/bin/sh` |
| `setsid` and `getsid` always failed | They use note groups (`rfork(RFNOTEG)`, `/proc/<pid>/noteid`) |
| `HOME` and `USER` were unset (Plan 9 has `home` and `user`) | The runtime supplies them, as it already did `PATH` and `SHELL` |
| The runtime's value for `RFNOTEG` was `0x20`, which is `RFMEM`; its "new note group" option had never worked | `0x8` |

Checks: `py9-commbig.py` (4 MB each way), `py9-aterm.py`, `py9-term-race.py` (SIGTERM and SIGKILL at delays from 0 to 100 ms), `py9-akill.py`.

## Modules added

| Module | What it took |
|---|---|
| `_decimal` | CPython's bundled libmpdec 2.5.1, built with its portable 64-bit arithmetic |
| `_bz2` | bzip2 1.0.8 |
| `_lzma` | liblzma from xz 5.8.1, with a hand-written `config.h` (single-threaded, C only, every filter) |
| `_ssl`, `_hashlib` | OpenSSL 3.0.18, cross-built by `build-openssl.sh` from the unmodified release archive (`no-asm`, static, entropy from `/dev/random`). HTTPS works with TLS 1.3 and certificate verification |
| `_ctypes` | libffi 3.5.2 (arm64 C and assembly from the release archive), plus two pieces of my own, below |
| `termios` | The runtime's console `tcgetattr`/`tcsetattr`; missing constants take Linux's values; `tcsendbreak` and `tcflow` fail with `ENOTTY` |
| `grp` | Builds and imports. Since run 9 the runtime has a one-entry user and group database (the current user, uid and gid 1000) |
| `_multiprocessing` | Real semaphores, below. `shared_memory` is unavailable (no POSIX shared memory by name) |

How `ctypes` works in a static executable with no dynamic loading:

- `CDLL(None)` and `ctypes.pythonapi` look names up in a table generated at link time: 4,061 symbols (the Python C API and the C and maths libraries). `CDLL("some.so")` fails with `OSError`.
- Callbacks: Plan 9 gives a process no memory that is both writable and executable, so libffi cannot write a callback's entry point at run time. The build has a fixed table of 4,096 trampolines in its text, used through libffi's static-trampoline interface. More than 4,096 callbacks alive at once fail with `MemoryError`.

How `multiprocessing` works:

- A lock or semaphore is a Plan 9 kernel semaphore in a memory segment of the `shared` class, which a forked child shares with its parent. `Lock`, `Semaphore`, `Queue`, `Pool` and `ProcessPoolExecutor` work across processes.
- `Value` and `Array` needed memory shared across `fork`. The runtime's anonymous shared `mmap` was a private copy in each process; it now comes from shared segments attached as needed (1 MB, 8 MB, 64 MB). A larger request still gets a private copy.
- `fork` is the default start method on Plan 9 (`multiprocessing/context.py`). In run 8 it was the only one. `spawn` works since run 9, with one limit: shared ctypes objects (`Value`, `Array`, and the `Arena` behind them) cannot be sent to a spawned child, because the shared memory has no name by which a process started by `exec` could attach it. `forkserver` is not offered: descriptors cannot be passed over a socket.

Runtime bugs the new modules' tests exposed, all fixed:

| Bug | Fix |
|---|---|
| Polling a pipe started a helper thread that read ahead from it. A pipe shared with another process (every multiprocessing queue) lost messages to whichever process had merely asked whether data was there | On a pipe the helper reads only when a waiting `poll` finds it empty; data already queued is seen through the pipe's stat length and read directly; a zero-timeout `poll` starts no read |
| `recv` on a stream socket that was not connected returned the connection number as data (the socket's control file was read). Python's `ssl` took it for bytes received before the handshake and refused to wrap the socket | `ENOTCONN` |
| Only 64 children and 32 uncollected exit statuses were tracked, and the kernel keeps at most 128 exit records for a parent that is not waiting: a large pool lost statuses (`waitpid` failed with `ECHILD`) | Tables of 4,096; statuses are collected as children exit |
| A failed `fork` left `errno` unset (Python reported `[Errno 0]`) | `ENOMEM` or `EAGAIN`, from the kernel's message |
| `_exit` in a child that had been forked from a thread killed the child with SIGKILL instead of exiting with its status | The "am I the main proc" test uses the pid, not the thread slot |

Changes to CPython itself are five files: `Lib/_sysconfigdata__plan9_.py` (new), Plan 9 branches in `Lib/multiprocessing/context.py` and `Lib/multiprocessing/heap.py`, an optional `_posixshmem` import in `Lib/multiprocessing/resource_tracker.py`, and `Lib/venv/__init__.py`. They are in `py9arm64/cpython314-plan9.patch`.

Limits:

- This 9front root has no CA bundle. Python looks for `/sys/lib/tls/cert.pem`; until one is there, pass `cafile=` or set `SSL_CERT_FILE`. pip brings its own bundle.
- OpenSSL is built without assembly, so its ciphers and hashes are the portable C versions.
- A named semaphore is visible only to the process that made it and processes forked from it afterwards.
- A pipe that one process polls with a timeout while another process reads it can still lose one message to the poller, if the poll times out and that process never reads the pipe again.
- A zero-timeout `poll` on a pipe reports end of file only after 64 calls in a row have found the pipe empty.

Checks: `py9-mods.py` (decimal, termios, grp, locks, queues, pools, bz2, lzma), `py9-ssl.py` (hashes, HTTPS fetch, a wrong host name refused), `py9-ctypes.py` (calls, variadic calls, 2,000 callbacks, `pythonapi`, a `Value` shared by three processes), and `pip install requests` followed by a `requests.get` over HTTPS.

## Failing tests fixed

After run 8 the work was the failing and hanging test files. Every fix is in the runtime or the port layer; none makes a test pass by skipping it. The larger ones:

| Area | Bug or gap | Fix |
|---|---|---|
| File locks | `flock`, `lockf` and `fcntl` locks all failed `ENOLCK` | Advisory locks kept as records in an exclusive-use file, `/tmp/.cc9locks`: whole-file and byte-range, shared and exclusive, blocking by retrying every 10 ms, released on close and when the owner dies. SQLite uses its normal locking VFS (built without WAL) |
| TCP bind | `bind` did nothing until `listen`, so a port in use was not reported, port 0 gave no port, and `getsockname` announced the port as a side effect | `bind` checks the port by announcing it on a throwaway conversation; port 0 picks a free port in 49152 to 65535; a bound socket connects from its port |
| Sockets | A blocking `recv` could not be woken by a signal or by `close` | Blocking stream sockets are read through a helper thread that reads only on demand and never ahead (an exec'd child still finds its input) |
| Sockets | `socket()` ignored `SOCK_CLOEXEC` and `SOCK_NONBLOCK`: every Python socket was inherited by exec'd children | Applied |
| Sockets | `dup` of a socket gave a descriptor that was not a socket (`ENOTSOCK`) | The copy is a socket; the connection stays up until the last copy closes |
| Sockets | `close` and `shutdown` on a non-blocking socket dropped data that `send` had accepted but the writer thread had not yet sent (the tail of a 5 MB `sendfile`, of a long HTTP reply) | `shutdown` drains first; `close` waits while the data is moving, measured on the clock |
| Sockets | Closing an IPv6 listener took 75 s; `setsockopt` refused `SO_OOBINLINE` and `IPV6_V6ONLY`; `getaddrinfo` with no host failed | Fixed. `IPV6_V6ONLY` is accepted on, refused off (no dual stack) |
| Processes | A process killed by a signal left its threads (each a Plan 9 proc) alive, holding its descriptors: the parent of a killed pool worker never saw it die, and `ProcessPoolExecutor` hung at exit | The dying process releases threads stuck in socket reads and ends the rest; each thread also marks itself in `/proc/<n>/args` so the parent can end any left over when it collects the child |
| Processes | A forked child closed descriptor 0 once the parent had ever made a socket (`sys.stdin` was `None` in children) | A zero-initialised field was taken for a descriptor |
| Processes | `getppid` wrong in forked children; `getuid` was 0, so tests took the root-only paths; no user or group database | Correct parent; uid and gid 1000 with one matching `pwd` and `grp` entry |
| exec | `#!` scripts naming `/bin/sh` or `/usr/bin/env NAME` could not run | The runtime reads the `#!` line itself for those two |
| Files | `unlink` removed directories; `lseek` on a pipe succeeded; `poll` did not report closed descriptors; `dup3` missing; device files were not `S_IFCHR`; `open` of a path under a missing directory gave `EACCES` | `EISDIR`, `ESPIPE`, `POLLNVAL` (`EBADF` from `select`), implemented, fixed, `ENOENT` |
| Locale, time | `setlocale` accepted any name; no time zones | Only `C` and `POSIX`; the 9front time zone file is read |
| multiprocessing | `spawn` start method missing | Works, with the limit given under "Modules added" |

Smaller ones: `umask` and creation modes, a replacement environment at `exec`, rename across directories, `sysconf` values for `ARG_MAX` and `OPEN_MAX`, `readlink` error codes, `setenv` argument checks, `TIOCGWINSZ` on a non-terminal, and the runtime's cached descriptors for `/dev/random` and `/dev/bintime` kept off descriptors 0 to 2.

Checks added: `py9-locks.py`, `py9-bind2.py`, `py9-sockdup.py`, `py9-inherit.py`, `py9-closefds.py`, `py9-poolkill.py`, `py9-poolkill2.py`, `py9-asyncore.py`, `py9-ftpd.py`, `py9-sockpair6.py`, `py9-shebang.py`, `py9-masskill.py` and others named `py9-*.py`.

Newly passing against run 8 (41 files): `test_fcntl`, `test_sqlite3`, `test_poll`, `test_select`, `test_gzip`, `test_zipfile`, `test_mmap`, `test_tempfile`, `test_thread`, `test_time`, `test_strptime`, `test_stat`, `test_fileio`, `test_posixpath`, `test_genericpath`, `test_ntpath`, `test_re`, `test_pickle`, `test_pickletools`, `test_httplib`, `test_imaplib`, `test_http_cookiejar`, `test_interpreters`, `test_py_compile`, `test_structseq`, `test_cext`, `test__locale`, `test_external_inspection`, `test_unicode_file_functions`, `test_asyncio.test_ssl`, `test_asyncio.test_streams`, `test_asyncio.test_tools`, six `test_concurrent_futures` files (including `test_process_pool`), `test_multiprocessing_fork.test_processes`, `test_multiprocessing_spawn.test_manager` and `test_multiprocessing_spawn.test_threads`. Files still failing with fewer failures: `test_ftplib` (1; it hung), `test_ssl` (6; it timed out in run 8), `test_subprocess` (5; 8 in run 8), `test_socket` (runs to the end).

Limits of these fixes:

- File locks are advisory records, honoured only by programs built on this runtime. There is no deadlock detection, and at most 1,024 locks at once. They need `/tmp`: h9 does not honour exclusive-use files on host-mounted directories.
- A TCP port that is bound but not yet listening is only remembered by the process: another process can take it before `listen`.
- `IPV6_V6ONLY` is not enforced on a wildcard bind.
- A killed process that nobody waits for keeps its threads until its parent collects it.
- uid and gid 1000 are made up, and every file is reported as owned by them. Id 0 is `none`. A file's access time cannot be set. There are no symlinks or hard links.
- At exit a process dials its own listening ports and shuts its connections down, to free threads blocked in h9's `/net`.

## Failing tests fixed, second pass

After run 13 the remaining failures were worked through again (runs 14 to 18). This time four of them were fixed in h9 itself, because the bug was h9's and the rule for this work is that a test is not made to pass by going around the bug. Those changes are listed under "h9 changes made". The runtime fixes:

| Area | Bug or gap | Fix |
|---|---|---|
| UDP | An unconnected socket could not `sendto` or `recvfrom` (118 tests) | With h9's new `headers` control: `bind` announces on the address asked for (IPv4 or IPv6), `sendto` and `recvfrom` carry the peer in the `/net` header, `connect` on a datagram socket records a peer and filters by it, a datagram is read whole and cut to the caller's buffer, `MSG_TRUNC` is reported |
| UDP | Two datagrams that arrived back to back were handed over as one, joined with the second one's header; two sent back to back went out as one | A datagram socket is always read one datagram per request, and written straight to `/net` |
| Sockets | `MSG_PEEK` was refused | The poll layer can show what is buffered without consuming it; works for streams, datagrams and `recvmsg` |
| Sockets | Calls on a closed socket's descriptor (`-1`) found a free table slot and succeeded; `read(-1)` likewise | Refused with `EBADF`; a descriptor that is open but not a socket is `ENOTSOCK` |
| Sockets | `getservbyname`, `getservbyport`, `gethostbyaddr` always failed; `inet_pton` refused every IPv6 address with an IPv4 tail; `getaddrinfo` ignored `AI_NUMERICHOST`, `AI_NUMERICSERV` and IPv6 zones | Services come from `/lib/ndb/common`, reverse names from `/lib/ndb/local` (loopback is `localhost`); the rest fixed |
| Sockets | `TCP_NODELAY`, `SO_LINGER`, `SO_BROADCAST`, `IPV6_V6ONLY` could not be set or read back | `TCP_NODELAY` and `SO_LINGER` go to h9's `sockopt` control; the others are remembered |
| Sockets | A read error on a socket was always `EIO` | The reader thread keeps the real error (`ECONNRESET`) |
| Signals | Hardware faults could not be handled | `sys: trap:` and `sys: fp:` notes run the program's `SIGSEGV`, `SIGILL`, `SIGFPE` handler (`faulthandler` prints its traceback) |
| Signals | `signal()` and `sigaction()` accepted `SIGKILL` and `SIGSTOP` | `EINVAL` |
| Exit status | A program's exit code went to its parent as `cc9exit=N`, which only this runtime reads: `rc` and APE `sh` saw status 1 for every failure, and h9's own exit code was 1 | Codes 1 to 255 are the bare number, as `rc` and APE write them; h9 now exits with Python's code |
| Files | A path under a directory without search permission failed `ENOENT` (9P's walk gives no error for the name it stops at); `opendir` reported every failure as `ENOENT` | The runtime looks at the nearest existing parent: `EACCES` if it cannot be searched. All eight owner modes now behave as POSIX (`py9-noperm14.py`) |
| Files | `rmdir` deleted a file; `isatty` was true for any descriptor that was not a file; `environ` ignored `setenv`; an `"a"` stream did not append after a seek; read-only and write-only streams were not enforced | Fixed |
| Limits | `RLIMIT_NOFILE` and `RLIMIT_FSIZE` were not kept or enforced | Kept per process; `open`, `dup`, `pipe` give `EMFILE`, `write` gives `EFBIG` |
| Users | No entry for id 0 (`test_tarfile` failed at import, never running its 772 tests) | Id 0 is `none`, as in 9front's `/adm/users`; it is not called root |
| `select` | A timeout under 1 ms was rounded down to "do not wait", so an event loop spun until its timer was due | Rounded up |
| C library | `strftime` flags and widths (`%4Y`, `%-m`), `printf` `%ls`, `setlocale` category checks, about 25 missing `strerror` texts | Added |

Checks added: `py9-batch14.py`, `py9-perm14.py`, `py9-misc14.py`, `py9-tty14.py`, `py9-fds14.py`, `py9-udp14.py`, `py9-udp6-14.py`, `py9-udp2-14.py`, `py9-sockmisc14.py`, `py9-shell14.py`, `py9-shell14b.py`, `py9-rmtree14.py`, `py9-noperm14.py`, `py9-unzip14.py`.

Two things tried and taken back: the runtime's private `/dev/bintime` descriptor was moved to a high number (h9 then warned about the descriptor count; it is now hidden from the program instead and closed at `exec`), and `pthread_kill` was made to report success when the target's note queue stayed full (the caller then waited for a handler that never ran; it reports `EAGAIN` again).

## h9 and runtime bugs fixed

After run 18 the h9 gaps and runtime shortcomings that were still open were fixed where they are bugs (runs 19 to 21). On the final source `zig build test` passes, `zig build integration` passes 666 of 755 cases with 88 skipped and the same one failure as before (`setrlimit and prlimit keep limits per process`), and `zig build design -- check` is clean. One unit test in `src/kern/qio.zig` asserted that an interrupted queue write fails; it now asserts the count. The h9 changes:

| Change | Files | What it fixes |
|---|---|---|
| The Plan 9 `alarm` system call (number 6), over the kernel's interval timer | `src/abi/plan9/syscall.zig` | The call killed its caller with `sys: bad sys call` |
| A proc waiting in a read or write of a `/net` data file, or in the open of a `listen` file, waits in the kernel on the host socket's readiness, not inside the host call. A note or ctl `kill` ends the wait; a TCP write that had sent part of its data returns that count | `src/host/devip.zig`, `src/kern/linuxnet.zig` | A blocked `send`, `recv` or `accept` could not be interrupted, and notes queued until the call returned |
| On macOS a send that must not wait sets the socket non-blocking for the call | `src/host/hostsock-posix.c` | `MSG_DONTWAIT` alone still blocks there for a large stream write |
| A note that ends a pipe (queue) write which is waiting for its reader returns the count already queued | `src/kern/qio.zig` | The write failed with `interrupted` though part of the data was in the pipe; a writer that started again, as Python does after `EINTR`, sent that part twice and then hung (`test_ignore` in both `test_misc` files) |
| An executor that cannot get a virtual CPU waits for one, if the machine has any | `src/executor.zig` | With about 55 children exiting together the host refused a new vCPU (`HV_NO_RESOURCES`) and the machine stopped with `HypervisorFailed` |
| The overlay's block table has a third level: a file can be about 513 GB, was 1 GB | `src/kern/dev/overlay.zig` | Offsets past the limit failed |
| A path of 1024 bytes or more fails the call with `name too long` | `src/abi/plan9/syscall.zig` | It posted the fatal note `sys: bad address in syscall` |
| `/net/tcp` ctl takes `hangup`; `bind` followed by `announce` of the same port is one binding | `src/host/devip.zig` | Both were refused |
| `/dev/user` and `/dev/cputime`; a 9front process's wait record carries its CPU times, and a parent's `cputime` includes its waited-for children | `src/kern/dev/cons.zig`, `src/kern/proc.zig`, `src/kern/linux.zig`, `src/kern.zig`, `src/kern/h9proc.h`, `src/machine.zig` | The files were missing and `time` printed zeros |
| A forked child shares the pages of a chunk that a `shared` segment covers whole, and copies them only if it comes to own them | `src/kern/mm.zig` | Each child was charged a private copy of every shared segment it inherited: 5 children of a 32 MB segment fit in 256 MB, now 60 do |

Each has an integration case in `tests/integration.zig` (eight new cases; fixtures in `tests/fixtures/alarm/`) except the vCPU wait, which is checked by `py9-masskill.py`. `MANUAL.md`, `spec/kernel.md` and `spec/abi-plan9.md` describe them.

The runtime changes:

| Bug | Fix |
|---|---|
| A non-blocking read of a pipe whose writer had just closed said `EAGAIN` once before end of file | The read gives the pipe's reader thread a turn before answering, and `close` of a write end waits a moment for the reader to see the end. The read also waits for data that is already on its way (in this process's write ring, in the kernel's queue, or in the reader thread's hands) |
| `nanosleep` rounded a wait under 1 ms down to none | Rounded up |
| `uname` reported the machine as `amd64` | `arm64` |
| `mmap` of a file copied it whole: for a file of 2 GB the copy could not be made and the process died with `bad address in syscall` (seen once `/tmp` could hold such a file) | A file over 1 GB is copied into a segment of its own (two for more than 3 GB) and blocks that are all zeros are skipped, so only the file's data takes memory. More than 6 GB is refused with `ENOMEM` |
| A connection to a listener in the same process was not yet known to the listener when `connect` returned (its acceptor thread had not come back with it) | `connect` to a loopback port that a listener in the process holds waits for the acceptor to have the call |
| An over-large file gave `EIO` | h9's "too large" and "file system full" errors map to `EFBIG` and `ENOSPC` |

Checks added: `py9-bigfile19.py`, `py9-bigmap19.py`, `py9-sendintr19.py`, `py9-rtfix19.py`, `py9-ignore19.py`, and `alarm19/`.

`regr.py` now gives each machine `--memory 4G`: `test_large_pool` runs 200 worker processes of about 7 MB each, more than the 1 GB default.

## Proposals, four more fixes, and other hosts

Third pass, after run 21.

### Proposals drafted

Two drafts in `design/`, unsigned, status `draft`. `zig build design -- check` passes with them.

| Proposal | What it proposes |
|---|---|
| `design/named-segments.md` | 9front's segment device `#g`: a segment made with `mkdir`, sized through `ctl`, read and written through `data`, and attached by name with `segattach`, so unrelated processes can share memory. Pages on first touch, counted once against `--memory`. Not bound by default, not for Linux processes |
| `design/exec-segments.md` | 9front's rule for running generated code: `segflush` makes the pages of its span executable when they are data, bss or an attached segment without `SG_NOEXEC`; the stack never. No host flag. This reverses a sentence of the accepted `segattach` proposal ("executable segments would be a host policy opt-in"), which the draft says and lists as its first open issue: the Linux ABI already lets a process map writable and executable memory |

### Four more h9 fixes

| Gap | Fix | Files |
|---|---|---|
| Exclusive-use files on host directories and `/env` | The kernel keeps the `DMEXCL` bit for `#U` and `#e` files by device and qid: one open at a time, the bit shown by `stat`, set and cleared by `wstat` (host files), until the file is removed or the machine ends. Not written to the host, and not applied to opens through `--serve` | `src/kern/excl.zig` (new), `chan.zig`, `sysfile.zig`, `linux.zig`, `src/kern.zig`, `src/abi/plan9/syscall.zig` |
| A connect to a bound, not listening port took 7.8 s to fail | The delay is macOS's (it drops the connect; host Python shows the same 7.78 s; Linux resets at once). h9 now refuses a loopback TCP connect to a port one of the machine's own conversations has bound and not announced | `src/host/devip.zig` |
| macOS `EPIPE` where Linux gives `ECONNRESET` | On a non-Linux host a send that fails with `EPIPE` reports the socket's pending `ECONNRESET` if it has one: the reset is reported once, then `EPIPE`, as on Linux | `src/host/hostsock-posix.c` |
| The process that attaches a `shared` segment paid for it twice | A chunk the segment covers whole has no pages of its own (they were never reached); it gets its own, zeroed, only if the segment leaves it. A 32 MB segment written all over now fits under `--memory 48m` | `src/kern/mm.zig` |

Each has an integration case (four new, fixtures `excl.c`, `netreset.c`, `shseg2.c`); none carries a proposal tag, as bug fixes have none. `MANUAL.md` and `spec/kernel.md` describe them. One earlier case (`a TCP conversation is bound and then announced, and hangs up`) compared the local address's form, which is `::` on macOS and `0.0.0.0` on Linux; it now compares the port.

Runtime fixes, all in the pipe layer (`cc9/runtime/poll.c`). The regression runs of this pass turned each one up:

| Fault | Seen as | Fix |
|---|---|---|
| A `poll` or a non-blocking read right after a write to a pipe in the same process could find nothing: the bytes were in the write ring, or in the reader thread's hands | `test_poll` `test_poll1` and `test_os` `test_readinto_non_blocking`, each about 1 run in 10 under load | The runtime counts the bytes a process writes to and reads from its own pipes, so `poll` and `read` know when some are in transit, and wait for them (bounded by time) |
| A non-blocking write said "full" when only the runtime's 64 KB ring was momentarily full, with room in the pipe behind it | `test_signal` `test_warn_on_full_buffer` failed, or took 200 s | The writer thread gets 20 ms to move before "full" is said, once per stall |
| Each small write waited 3 ms for the ring to drain even when the pipe was full | The same test: 65 536 one-byte writes at 3 ms each | The wait applies only when the ring was empty |
| `close` left the writer thread blocked on data the peer would never read, which kept the connection open | `test_ssl` `test_nonblocking_send` hung once pipes filled properly | `close` wakes the writer, and doesn't wait for ever on bytes written while the descriptor was non-blocking |

### Results on three hosts

| Host | Engine | `zig build test` | `zig build integration` |
|---|---|---|---|
| Mac (arm64, macOS) | hvf, hcpu | 594 of 618 pass, 24 skipped | 670 of 759 pass, 88 skipped, 1 fails: `setrlimit and prlimit keep limits per process`, which the unmodified tree fails on yellowfin too |
| yellowfin (x86_64, Ubuntu 22.04, new workspace `~/workspace/hyper9`) | kvm, amd64 root | 821 of 852 pass, 31 skipped | 657 of 759 pass, 91 skipped, 11 fail. The unmodified tree (`~/workspace/hyper9-base`) fails the same 11 there: nine 9P2000.L cases that use `diod`, one IPv6 UDP case, and `setrlimit` |
| win11-dev (x86_64, Windows 11 VM on yellowfin, new workspace `C:\Users\seant\workspace\hyper9`) | hcpu, amd64 root | 786 of 851 pass, 65 skipped | 574 of 759 pass, 185 skipped, none fails |

The first Windows integration run failed three of the new network cases, and each was a fault in h9 on Windows, now fixed:

| Fault on Windows | Fix | File |
|---|---|---|
| A conversation bound or announced with no address took only IPv6, so a connect to `127.0.0.1` was refused | IPv6 sockets take IPv4 too, as on Linux and macOS | `src/host/ipsock-win32.c` |
| The error string of a failed send read "The operation completed successfully": calls between the send and the string cleared the last error | The send's error is kept and restored for the string (`h9so_senderr`), on every host | `src/host/hostsock-win32.c`, `hostsock-posix.c`, `hostsock-wasm.c`, `devip.zig` |
| Every write to a reset connection said reset, where Linux says it once | A conversation reports the reset once, then a closed connection | `src/host/devip.zig` |

The Windows build also compiles the `linger` and send code that was unbuilt before. The yellowfin failures were not looked into: they are the same on the unmodified tree.

Python regression on the final h9 and runtime, run 27: 407 files pass, 24 fail, 99 are skipped, none crashes or times out. Against run 21 the one difference is `test_ssl` `test_preauth_data_to_tls_client`, which now passes (the `EPIPE` fix). 101 failing tests remain, all in the table under "What still fails". Runs 22 to 26 are the intermediate ones that showed the runtime faults above.

`claude-debug/remote19/` has the scripts that copy the working tree to the two hosts and run the builds there. The copies are of the uncommitted tree, not git clones.

## h9 changes made

The first four changes to the h9 source tree (those of the second pass; the later ones are in the section above). All are uncommitted. `zig build test` passes. `zig build integration` passes except one case that fails the same way with the h9 binary from before these changes (`setrlimit and prlimit keep limits per process`: a Linux guest's `mincore` returns `EINVAL` where the fixture expects `ENOMEM` on the hvf engine).

| Change | Files | Why |
|---|---|---|
| `/net/udp` takes ip(3)'s `headers` control: a read gives a datagram behind a 52-byte header naming its sender, a write sends to the address in the header. Each destination goes through the same policy checks as a `connect` | `src/host/devip.zig` | An unconnected UDP socket could not be written for 9front programs at all |
| `sockopt linger N` on a TCP conversation (0 resets on close, negative turns it off) | `src/host/hostsock.h`, `hostsock-posix.c`, `hostsock-win32.c`, `devip.zig` | `SO_LINGER` |
| A 9front process's `stat`, `fstat` and directory reads report host, overlay and built-in-root files with the mount driver's letter `M`, not `U`, `O`, `H` | `src/kern/sysfile.zig`, `src/abi/plan9/syscall.zig` | APE's `stat` calls a file with any other letter a character device, so APE `sh` refused to run every program. Linux processes and the kernel's own callers still see the device's letter |
| The overlay (`/tmp`) refuses a 9front process's open of a directory without read permission and its walk into one without execute permission | `src/kern/dev/overlay.zig` | It enforced permission on files only. Not applied to Linux processes, which run as root there |

Also changed: `MANUAL.md` (section 15), `spec/kernel.md`, `spec/sandbox.md`, and four new cases in `tests/integration.zig`. The Windows half of `linger` is written but not built or run here.

## h9 gaps found

These are in h9, not the port. The rows marked fixed are the changes listed above.

| Gap | Effect | Status |
|---|---|---|
| Plan 9 `alarm` system call (number 6) is rejected with the fatal note `sys: bad sys call` | `signal.alarm()` killed the interpreter; this was all four crashing test files (`test_io`, `test_selectors`, `test_socket`, `test_concurrent_futures.test_shutdown`) | Fixed in h9; the runtime still uses its timer thread |
| A write to a `/net/tcp` data file that is blocked on a full connection is not interrupted by a note; the notes queue (five at most, then `note not posted`) until the write returns | A signal cannot interrupt a blocked TCP send: `test_wsgiref` `test_interrupted_write` | Fixed in h9 |
| A segment of the `shared` class is charged in full, touched or not, against `--memory` in every process that inherits it | A 32 MB shared segment limited a process to 27 children under the default 1 GB | Fixed in h9, for the children and (third pass) for the process that attaches it |
| A path of 1024 bytes or more posts the fatal note `sys: bad address in syscall` (`name_buf` in `src/abi/plan9/syscall.zig`); 9front fails the call instead | Process death on a long path | Fixed in h9; the port layer's guard stays |
| `/net/tcp` ctl rejects 9front's `hangup` message (`src/host/devip.zig`) | Programs written for 9front cannot hang up a connection | Fixed in h9 |
| `/net/udp` had no `headers` control | An unconnected UDP socket could not send to or receive from arbitrary peers: 118 failing tests in run 13 (`test_socket`, `test_asyncio.test_events`, `test_asyncio.test_sock_lowlevel`, `test_asyncio.test_base_events`) | Fixed in h9 |
| About 55 or more forked Python children running at once stop the machine with `HypervisorFailed` on the default CPU count; with `--cpus 2` or `--cpus 4` the same run completes, with `--cpus 1` the parent is killed, with `--memory 4G` it hangs. 150 native `sleep` processes exiting together are fine | `test_large_pool` in both `test_misc` files; reproduction `py9-masskill.py exit 60` | Fixed in h9 (the host ran out of vCPUs while exiting ones still held theirs) |
| A proc blocked in a read of a host socket, or in the open of a `listen` file, is not woken by a note or by ctl `kill` | A blocked `accept` or `recv` cannot be interrupted | Fixed in h9; the runtime's acceptor and reader threads stay |
| `bind` then `announce` on one conversation fails; a connection to a bound, not listening port takes 7.8 s to fail | A bound port cannot be held before `listen` | Both fixed in h9; the slow refusal was macOS's, and h9 now refuses such a connect itself |
| No `linger` socket option | `SO_LINGER` failed `ENOPROTOOPT`: 4 `test_ssl` tests | Fixed in h9 |
| Exclusive-use files (`DMEXCL`) are honoured on `/tmp` but not on host-mounted directories or `/env` | The lock table must live in `/tmp` | Fixed in h9 (third pass): the machine remembers the bit |
| File trees reported `Dir.type` `U`, `O` or `H`, not `M`; APE's `stat` then reported files as devices and APE `sh` refused to run any program ("cannot execute") | `shell=True` ran only shell builtins: the shell tests in `test_subprocess`, `test_popen`, `test_asyncio.test_subprocess` | Fixed in h9 |
| The overlay (`/tmp`) did not enforce read or search permission on directories | A mode 0 directory could be listed and walked: `test_httpservers` `test_get`, `test_pathlib` `test_copy_dir_no_read_permission` | Fixed in h9 |
| On a macOS host a write to a connection the peer has reset fails with the host's `EPIPE`; Linux reports `ECONNRESET` first | `test_ssl` `test_preauth_data_to_tls_client` gets `BrokenPipeError` | Fixed in h9 (third pass) |
| A file offset past 2 GB in `/tmp` fails `EIO` | `test_io` `test_large_file_ops` | Fixed in h9 (the limit was 1 GB; now about 513 GB) |
| No `#g` named segments | No POSIX shared memory, no shared ctypes for spawned children (20 tests in `test_multiprocessing_spawn.test_processes`) | Open |
| No `/dev/user`, no `/dev/cputime`; no memory that is writable and executable | User name comes from `/proc/<pid>/status`; ctypes callbacks use fixed trampolines | `/dev/user` and `/dev/cputime` added to h9; writable and executable memory is open |
| Killing a process's main proc leaves its other procs (threads) alive; "machine stopped" is reported when the first process exits while a thread is stuck | See "Failing tests fixed", Processes | Worked around in the runtime |

## What still fails, by cause

Run 27: 101 failing tests in 24 files (run 21 had 102 in 25; the `test_ssl` reset test has passed since). No file crashes or times out.

| Cause | Tests | Where |
|---|---|---|
| Shared ctypes cannot reach a spawned child (no named shared segments) | 20 | `test_multiprocessing_spawn.test_processes` |
| No installed tree (`Makefile`, `pyconfig.h`, `build-details.json`) | 19 | `test_build_details` (13), `test_sysconfig` (6) |
| No symlinks or hard links on 9front | 15 | `test_pathlib` (3), `test_posix` (3), `test_site` (3), `test_tarfile` (3), `test_venv` (2), `test_shutil` `test_chown` |
| No `forkserver` start method, so the default is `fork` where 3.14 expects `forkserver` or `spawn` | 14 | both `test_misc` files (5 each), `test_asyncio.test_events` (4) |
| 9front's own `zip`, `unzip`, `tar` and `bunzip2` are not the tools the tests expect | 7 | `test_bz2` (4), `test_shutil` (3) |
| No pseudo-terminals | 6 | `test_pty` (3), `test_pyrepl` (2), `test_repl` |
| File names must be UTF-8 (the tests make names that are not) | 6 | `test_os` (3), `test_utf8_mode` (2), `test_unicode_file` |
| No `_posixshmem` module (no named shared segments) | 2 | `test_import` in both `test_misc` files |
| A named semaphore left by a killed process is not reported by the resource tracker | 2 | `test_resource_tracker` in both `test_misc` files |
| The kernel writes "warning: process exceeds N file descriptors" to the process's standard error, as 9front does; the test wants it empty | 2 | `test_large_pool` in both `test_misc` files (the 200-worker pool itself gives the right answer) |
| No loadable extension modules (the build is static) | 2 | `test_datetime` `test_type_check_in_subinterp` |
| A file's access time cannot be set | 2 | `test_mailbox` |
| No urgent data on `/net` (`MSG_OOB`) | 1 | `test_ftplib` `test_abort` |
| No descriptor passing (`SCM_RIGHTS`) | 1 | `test_socket` |
| No `mkfifo` | 1 | `test_cprofile` |
| No `dlopen` constants (`RTLD_LAZY`) | 1 | `test_posix` |

Every failing test is in this table; the counts are from `failsum-run27.tsv`. None is an h9 bug that was listed as open and fixable; what is left is what 9front or the static build does not have.

h9 gaps not fixed, and why:

| Gap | Why it is left |
|---|---|
| `#g` named segments; memory that is writable and executable | Proposed, not built: `design/named-segments.md` and `design/exec-segments.md` |
| Exclusive use isn't kept on the host or applied to `--serve` clients | The bit is the machine's memory of it; keeping it on the host needs the design in `design/host-metadata.md` |
| No integration case for the vCPU wait | It needs about 60 processes exiting at once on the hvf engine; checked by `py9-masskill.py` |

## Files

Everything for the port is under `claude-debug/`. The h9 source tree has the uncommitted changes listed under "h9 changes made" and "h9 and runtime bugs fixed"; `py9arm64/h9-before-udp-headers.bin` is the h9 binary from before them.

| Path | What it is |
|---|---|
| `py9arm64/build-rt.sh`, `build-libm.sh` | Build the runtime (`out/libcc9c.a`) and openlibm (`out/libcc9m.a`) for arm64 |
| `py9arm64/n9syscall_arm64.s`, `setjmp_arm64.s`, `plan9_arm64.ld`, `cstubs.c` | The arm64 layer: system-call stubs, setjmp, linker script, path guard, process-wide cwd, `fma` |
| `py9arm64/build_py314.py` | Builds `out/py314/python.aout` from `cpython314/src` |
| `py9arm64/pycfg314/pyconfig.h`, `py314port/` | CPython configuration and the small compatibility layer (named semaphores, termios and grp additions; `xzcfg/`, `ffi9/` and `openssl9.h` configure liblzma, libffi and OpenSSL) |
| `py9arm64/build-openssl.sh` | Cross-builds OpenSSL into `out/openssl/` |
| `py9deps-dl/` | The downloaded release archives (bzip2, xz, OpenSSL, libffi), unpacked and unmodified |
| `py9arm64/cpython314-plan9.patch` | The five changed files in CPython's tree, as a diff against the 3.14.11 release |
| `py9arm64/run314.sh` | Runs the build under h9 (`H9FLAGS="--net enable"` for listening sockets). `site-packages314/` is mounted writable as `site-packages`; `PY9_NOSITE=1` leaves it out |
| `py9-certs/cert.pem` | A copy of the Mac's CA bundle, for the HTTPS check |
| `py9arm64/regr.py` | Runs the regression suite, one h9 machine per test file |
| `py9arm64/regr-results-run{1..27}.tsv`, `regr-logs*/` | Results and logs of the runs |
| `py9arm64/failsum.py`, `failsum-run{9..27}.tsv`, `tb.sh` | Lists every failing test of a run with its error (file, test, error); `tb.sh` prints one test's traceback from a log |
| `py9arm64/h9-zigtest14.log`, `h9-integ14.log` | h9's unit and integration test output after the second pass's h9 changes |
| `py9arm64/h9-zigtest20.log`, `h9-integ20.log`, `h9-design20.log` | The same, and the design check, on the final h9 source |
| `py9arm64/agent9-cc9-arm64.patch` | Every change to agent9's cc9 runtime, as a diff against commit 9ffdb9c |
| `py9arm64/h9-zigtest27.log`, `h9-integ27.log` | The same after the third pass |
| `remote19/` | Scripts for the yellowfin and win11-dev workspaces: `sync.sh`, `setup-yellowfin.sh`, `yf-run.sh`, `win-push.sh`, `win-setup.sh`, `win-run.sh` |
| `py9-*.py` | Small reproductions (fork, pipes, sockets, HTTP server, floats) |

## Correction to the earlier research report

`python3-on-9front-research.md` describes python9 as a kencc/APE build without threads or ssl. That is what its READMEs say; the actual `python9-v0.2.0` release is the cc9 build, with threads, `ssl`, `sqlite3` and pydantic-core.

## Web host build and test (Dec 29)

`zig build web` succeeds with the changes, including the `h9so_senderr` stub in `src/host/hostsock-wasm.c`. It needed the pinned `wasm-opt` (`scripts/fetch.sh binaryen`), the 386 ISO unpacked to `.local/9front/root386`, and Node 26 from Homebrew.

| Run | Passed | Skipped | Failed | Log |
| --- | --- | --- | --- | --- |
| `zig build integration -Dweb`, first | 284 | 469 | 6 | `py9arm64/h9-web28-integ.log` |
| The same, after the test changes below | 284 | 474 | 1 | `py9arm64/h9-web28-integ2.log` |
| The same, after the guest `h9` script fix | 285 | 474 | 0 | `py9arm64/h9-web28-integ3.log` |

- The six first-run failures were all new cases. Five need `/net/tcp`, which the web host doesn't have, and are now in `web_skips`. The sixth expected non-zero CPU time, which the web host can't measure; it expects zero there.
- The one second-run failure is `a child runs and its exit status comes back [child-machines]` (`file does not exist: '/proc/60'`). It passed in the first run, 3 of 3 alone, and 6 of 6 with the other child-machine cases. It was a race in the guest `h9` script (`src/guest/bin/h9`): it tested that its input-copy process existed and then opened that process's note file, and a failed open ended the script with the error as its status. `child-race29.sh` showed it in 7 of 150 child starts on the web host and 0 of 150 natively; with the open in a subshell it is 0 of 300 on the web host.
- `zig build web-test` was not run: it drives Chromium.

The `exec-segments` draft was revised the same day: a `mem.codegen` sandbox capability (on by default, off in `tight`), the flush described per engine, and the span widened to 64 KB chunks.
