# AI Contributions — hyper9 (the `py9-fixes` branch of this fork)

*About AI slop.* Fair enough: a machine wrote this file, and the code on this branch that it describes. Call it instant ramen: it's fast, it's cheap, it's genuinely edible, and nobody should pretend it simmered on a stove all afternoon. The honest answer isn't a claim about quality. It's the record below: what the person directing the work asked for, what the model wrote, what the model got wrong, and which of those mistakes h9's integration cases, CPython's own test suite, and runs on Linux, Windows, and the web host caught. Where AI-written code had a defect, it's written down here in the same detail as the wins. Bon appétit, but mind the sodium content.

Tracks what AI helpers contributed on this fork's branches versus the people directing them. It doesn't cover upstream's history.

## Human maintainers

hyper9 is Jeff Lindsay's project (`progrium/hyper9`): its design, its proposal process, and its direction are his. When this branch was cut the repository had 671 commits since November 2026: 338 by him, 228 by AI helpers he directed, and the rest by automation. Upstream marks AI-assisted documents with an `h.d.a.` signature rather than a ledger like this one.

The work on this branch was directed by the fork's owner, called the contributor below. They chose every goal, corrected the course several times, and made the design calls recorded here.

## Contributions

### 2026-12-29 — The `#g` segment device and code a program makes at run time (Claude Fable 5.2)

**What the contributor asked for.** "implement the named-segments and exec-segments proposals", the two drafts from the entry below, after accepting them in conversation with three changes of their own: "Add sandbox, address flush, widen span."

**What the AI did.** About 1,200 LOC in `src/`, unit tests included:

- `src/namedseg.zig` (new, ~600 LOC): the per-machine table of named segments, their pages, modes and limits, and the calls the device makes into it.
- `src/kern/dev/segment.zig` (new, ~340 LOC): the `#g` device: `mkdir` makes a segment, `ctl` sizes it, `data` reads and writes it.
- `src/segment.zig`, `src/kern/mm.zig`, `src/abi/plan9/syscall.zig`, `src/abi/plan9/loader.zig` (~180 LOC): `segattach` by name, the pages kept across `exec`, and `segflush` making the flushed span executable.
- `src/policy.zig`, `src/cli.zig`, `src/main.zig`, `src/machine.zig` (~85 LOC): the `mem.codegen` capability, `--codegen` and `--no-codegen`, and the plan's `codegen` line.
- Tests: 12 integration cases (~150 LOC), two C fixtures (~325 LOC), and unit tests in the files above. Docs: ~30 LOC in MANUAL.md and `spec/`, and both proposals updated.

**How it was checked.** The 12 tagged cases pass on macOS arm64 (hvf, hcpu), Linux amd64 (kvm, sud, hcpu), Windows amd64 (hcpu) and the web host. `zig build test` passes on the first three. The full integration suite was run on macOS only (one failure, the `setrlimit` case that fails without this change). The Linux, Windows and full macOS runs predate a last tidy-up of the device and weren't repeated; the tagged cases and unit tests were rerun on macOS after it. Both proposals are still `draft` and unsigned, so the tagged cases run only under `zig build proposal`.

**Where the build departs from the drafts.** The AI changed both drafts to match what it built rather than the reverse: a named segment's pages are allocated when `va` is written, not on first touch; a segment owns its 64 KB chunks whole, so an attach can fail with "segments overlap"; exec-segments' Done criteria became integration cases instead of engine cases, and it now depends on named-segments. The contributor hasn't reviewed these changes.

**Defects in the AI's work, and how each was caught.**

- Host calls returned `c_long`, which is 32 bits on Windows. The Windows cross-compile caught it.
- A segment directory always showed mode `r-xr-xr-x`, because the generic `stat` invents a directory's mode. The mode case caught it.
- The device first kept names in a shared buffer indexed by process id, where two processes could collide. The AI found it rereading its own code; no test did.
- Several new cases were wrong before the code was: rc redirections in the wrong order, `ls` quoting `#g` names, and a case that read a plan back on a different engine than printed it. Running them caught each.

**Investigated and ruled out.** One unit test (`sync.test.sleep returns once its condition holds`) failed once on macOS and didn't fail again in later runs; it wasn't investigated.

### 2026-12-29 — Fixes found porting CPython 3.14 to 9front on arm64, two draft proposals (Claude Fable 5.2)

**What the contributor asked for.** In order: research Python 3 for Plan 9, run an existing port under h9, then "Trial approach 1 to building an arm64 python 3 for 9front/hyper9", then "Change the target to Python 3.14, and continue until it works." Later: "Can you address signal/alarm issues by layering on top of notes?", "Fix failing tests", "Fix the h9 and runtime bugs", and "Propose a design for #g named segments, and writable-and-executable memory; attempt fixes for exclusive use, long refusal, EPIPE, and double shared segments", with builds and tests on Linux and Windows hosts, and then the web host. The contributor decided the three open points of the exec-segments draft: a sandbox capability, the flush addressed per engine, and a wider span.

**What the AI did.** The port itself (a C runtime patch and a CPython build) lives outside git, in `claude-debug/`. What's committed here is what the port's test runs showed h9 lacked or got wrong, about 880 LOC in `src/`:

- `src/host/devip.zig` and the `hostsock` files (~300 LOC): UDP `headers` mode, `linger`, `hangup`, net I/O that a note ends, a quick refusal of a loopback connect to a bound port that isn't announced, a reset reported once, and three Windows faults (IPv6-only sockets, a send error that read as success, a reset reported on every write).
- `src/kern/` and `src/abi/plan9/syscall.zig` (~330 LOC): `alarm`, `/dev/user`, `/dev/cputime`, a child's times in its wait record, the mount driver's letter in `stat`, exclusive use on `#U` and `#e` (`src/kern/excl.zig`, new), long paths, and a queue write a note interrupts.
- `src/kern/mm.zig` (~105 LOC): a shared segment charged once, and fork lending.
- `src/kern/dev/overlay.zig` (~80 LOC), `src/executor.zig` (~25 LOC), `src/guest/bin/h9` (3 LOC).
- Tests: ~160 LOC of integration cases and ~370 LOC of C fixtures. Docs: ~50 LOC in MANUAL.md and `spec/`.
- Two unsigned draft proposals, `design/named-segments.md` and `design/exec-segments.md` (~280 lines), neither built, and two reports in `claude-debug/`.

**How it was checked.** `zig build test` and `zig build integration` on macOS (HVF), Linux amd64 (KVM), and Windows amd64; `zig build integration -Dweb` and `zig build web-test` on the web host; and CPython's regression suite on the port (407 test files pass, 24 fail). The Linux and Windows runs were made before the last two changes (the guest `h9` script and the web skip list) and weren't repeated after them.

**Defects in the AI's work, and how each was caught.**

- Three of the new network cases failed on Windows. Each was a real fault there in code the AI had just written or relied on, and the Windows integration run caught them.
- A new case compared a local address that reads `::` on one host and `0.0.0.0` on another. The Linux run caught it.
- Six new cases failed on the web host: five need a network it doesn't have and weren't in its skip list, and one assumed CPU time can be measured there. The web integration run caught them.
- The AI added a stub to `src/host/hostsock-wasm.c` and reported the work done without building the web target. The contributor asked for the web build, which is how it got compiled.
- The AI rebuilt h9 in the middle of one of its own regression runs, against a standing instruction, which spoiled that run. It was rerun.
- In the port's runtime (not in this repository), four faults in the AI's pipe layer were found by CPython's tests, some only after several wrong theories.
- The AI's first attempt to split these commits by topic left the tests and docs in one commit of their own: the new cases sit in one block of `tests/integration.zig`, and it didn't split them by line. Several source commits therefore don't carry their tests, and no commit but the last was built on its own.

**Investigated and ruled out.** Eleven integration cases fail on the Linux host and one on macOS; the same cases fail on unmodified upstream `main` there, and they weren't investigated further. A child-machine case that failed once on the web host turned out to be a race in the guest `h9` script that predates this branch (7 of 150 starts), and is fixed here.

**Corrections from the contributor.** They redirected the port from amd64 to arm64 and from an older Python to 3.14, pointed out that infrastructure for the Windows host already existed when the AI started to rebuild it, and asked for the remaining web failure to be chased when the AI had reported it as intermittent and left it.

**Division of labor.** The contributor set the goals and made the decisions; the AI wrote all of the code, tests, proposals, and reports on this branch. Neither proposal is signed, and the AI can't sign them.
