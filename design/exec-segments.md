---
slug: exec-segments
title: Executable segments after segflush
status: draft
created: 2026-12-28
authors: [seantrue]
depends: [named-segments]
areas: [kern, plan9, engine, sandbox, cli, tests]
branch: [py9-fixes]
---

# Proposal: Executable segments after segflush

## Abstract

Let a 9front process run code it has written into its own memory, by 9front's rule: memory in the data segment, the bss, or an attached segment becomes executable when the process calls `segflush` on it. A sandbox capability, `mem.codegen`, says whether a machine's 9front processes may: it's on in the default profile and off in the tight one. Today nothing a 9front process can write is ever executable, so a program that generates code (a JIT, or a foreign-function library that builds a callback's entry code) can't run under h9, though it runs on 9front and a Linux process in the same machine may map memory writable and executable.

## Background

### 9front's rule

From the pinned revision (`602faae9`), `port/fault.c` and `port/segment.c`:

- A page is mapped without execute permission if its segment has `SG_NOEXEC` or the segment's `flushme` flag is clear (`fixfault`).
- The stack segments are created with `SG_NOEXEC`. Text has `flushme` set when it's loaded.
- `segflush(va, len)` sets `flushme` on each segment the span touches, drops the span's mappings so they fault in again, and has the pages' caches flushed.

So on 9front a program writes code into data, bss, or an attached segment, calls `segflush` on it, and jumps to it. The segment stays writable. A program that never calls `segflush` has no writable memory it can execute. `segattach` takes `SG_NOEXEC` for a segment that must never be.

### h9 today

- **9front processes.** Data, bss, the stack, and attached segments are mapped without execute permission. [segattach](epoch-0/segattach.md) decided attached segments are "never executable" and said: "executable segments would be a host policy opt-in, not the guest's choice by leaving out `SG_NOEXEC`. Otherwise any guest could turn off W^X." `segflush` checks its span and does nothing (`Space.segflush` in `src/segment.zig`).
- **Linux processes.** `mmap` and `mprotect` take `PROT_WRITE` with `PROT_EXEC` and map what's asked (`protFromLinux` in `src/abi/linux/mm.zig`). JITs in Linux programs depend on it.
- **Engines.** `engine.Perms` has `exec` beside `write`, and `AddressSpace.codeChanged(va, len)` tells an engine that executable pages were written by the kernel, so hcpu drops its translations of them.

### What needs it

The CPython port in `claude-debug/` builds libffi's callback entry code at run time, and Go's and other runtimes' ports to Plan 9 that generate code would too. The port works around it with a fixed table of entry points compiled in, which limits the number of callbacks and doesn't help any other program.

## Proposal

In a machine with the `mem.codegen` capability, `segflush(va, len)` makes the pages of its span executable, when they belong to the caller's data up to its break, or to an attached segment without `SG_NOEXEC`.

### What segflush changes

- **The span, widened to chunks.** The span is rounded out to `mm.chunk_size` (64 KB), the unit the address space maps memory in, and clipped to the segment each part of it lies in (for data, to the break). Those pages gain execute permission. 9front marks the whole of each segment the span touches; a program that flushes what it wrote, as the manual says to, behaves the same on both.
- **What stays as it is.** The stack is never executable and `segflush` on it succeeds and changes nothing, as on 9front. Text is executable already. A span outside every segment is `Ebadarg`.
- **`SG_NOEXEC`.** `segattach` keeps the bit, and `segflush` leaves such a segment's permissions alone.
- **Writable still.** The pages keep their write permission: a read-only segment's stay read-only, the rest are writable and executable.
- **Writes after the flush.** A write to an executable page by the guest takes effect for execution no later than the next `segflush` of it. A later `segflush` of pages that are executable already changes no permission and flushes again, which is how a program replaces code.
- **`rfork`** carries the permissions with the mappings: a child, or an `RFMEM` sibling, can run what the parent flushed. **`exec`** starts a new image with none. A segment kept across `exec` keeps its permissions, as it keeps its contents.
- **`brk_`.** Memory the break grows into isn't executable. If the break shrinks below flushed pages and grows again, they come back zeroed and not executable.
- **`/proc/n/segment`** doesn't change: 9front's format has no column for it.

### The flush

`segflush` already calls `AddressSpace.codeChanged(va, len)` after its check, and that call is the flush on every engine. It's made after the permissions change, for the widened span:

| Engine | What `codeChanged` does |
| --- | --- |
| HVF, KVM, WHP on arm64 | Bumps the address space's epoch. Each vCPU that runs the space sees it before its next run and enters through the shim's flush, which drops its TLB and runs `ic ialluis`. The caller is in the kernel, so it runs flushed code when `segflush` returns. |
| KVM, WHP on amd64 | The same epoch, for the TLB. x86 keeps instruction fetch coherent with stores, so there's no cache to flush. |
| sud | On arm64, `syncCode` over the host pages behind the span. On amd64, nothing. |
| hcpu (native and web) | Drops what was decoded or compiled from the span's pages. |

The guest wrote the bytes itself, through its own mapping, so the data side needs nothing from the host. On arm64 the hypervisor engines also let a guest run `ic ivau` and `dc cvau` at EL0 (`SCTLR_EL1.UCI`), so a runtime that flushes for itself works too.

**A sibling that's running.** A process sharing the space (`RFMEM`) that is in guest code on another vCPU while `segflush` runs picks the epoch up at its next entry. On arm64 `ic ialluis` reaches every CPU of the VM, so its cache is flushed when the caller's is; its TLB may hold the old permission until then, so a jump into the new code can fault once and is retried after the entry. The work includes making that retry sure: a fault for execute on a page whose mapping allows it re-enters and isn't posted as a note.

### The capability

| Capability | Mechanism |
| --- | --- |
| `mem.codegen` | `segflush` gives its span execute permission. Without it `segflush` checks its span and flushes, as today, and nothing a 9front process can write is executable. |

- **Profiles.** On in the default profile, off in `tight` and under `--sandbox`.
- **Flags.** `--codegen` and `--no-codegen` override the profile, as other explicit flags do. A plan has the line `codegen on` or `codegen off`, and `--print` writes it out.
- **`Machine.Options`.** `Policy.codegen: ?bool = null`; null means the profile's default.
- **Narrowing.** `policy.narrow` can turn it off and never on, so a child machine has it only if its parent does.
- **Without it,** `segflush` still succeeds: a program can't tell the difference until it jumps, and then gets the exec fault it gets today. An error from `segflush` would break programs that call it and never run the memory.
- **Linux processes** are outside it. They map memory writable and executable in either profile, as they do now.

## Rationale

**Why a capability, and why it's on by default.** [segattach](epoch-0/segattach.md) said executable segments "would be a host policy opt-in, not the guest's choice by leaving out `SG_NOEXEC`. Otherwise any guest could turn off W^X." This proposal keeps the host's say and changes the default from off to on:

- W^X inside a guest protects the guest's programs from their own bugs, not the host from the guest: the guest's code runs at the guest's privilege either way. 9front leaves that choice to the program, through `segflush` and `SG_NOEXEC`, and a program written for 9front expects it. Off by default, every user of a JIT would have to find the flag.
- The Linux ABI came later and lets a process map memory writable and executable under every profile, so the default profile has no W^X guarantee to keep.
- The tight profile is for running code that isn't trusted to be correct, where a heap overflow that can't run what it wrote is worth more than a JIT. So it's off there, and one flag turns it on.

**Why `segflush` succeeds without the capability.** It always has, and programs call it after loading code they may never run. Failing at the jump, with a note that names the address, is what such a program gets today.

**Why keep `segflush` as the gate,** not make data executable from the start. It's 9front's rule, and it keeps the property that a program which never asks has no writable, executable memory: an overflow in an ordinary 9front program still can't run from the heap.

**Why chunks, not pages or the segment.** A JIT flushes many small spans. With the page as the unit each one would split the mapping it's in, and a few thousand of them make every later lookup and `rfork` slower. The chunk is the unit `Mm` already maps and copies in, so a flush changes whole chunks and neighbouring flushes merge. It's still far less than 9front's whole segment: the rest of a heap stays non-executable. A program that flushes one page and runs code in another chunk works on 9front and faults here; the fault's note names the address, and such a program is wrong by the manual.

**Why not a new segment class or attribute.** agent9's runtime uses a patched 9front kernel with an `SG_EXEC` attribute. Stock 9front has no such bit, and `segflush` already says what's wanted.

## Compatibility

- **Programs:** one that writes code and calls `segflush` before running it works, where it got an exec fault. One that doesn't call `segflush` faults as before, and as on 9front.
- **[segattach](epoch-0/segattach.md):** its case "executing from an attached segment posts an exec fault" stays true without a `segflush`. Its statements that attached segments are never executable, and that `segflush` only checks its span, are replaced by this proposal.
- **CLI and plans:** `--codegen`, `--no-codegen`, and the plan line `codegen on|off` are new. A plan without the line takes its profile's default.
- **`Machine.Options`:** `Policy.codegen` is new and defaults to the profile's setting, so an embedder that sets nothing gets the default profile's `on`.
- **Sandbox profiles:** `tight` and `--sandbox` behave as today. The default profile gains the capability.
- **The root tree, `third_party/`:** unchanged.
- **Engines:** no new operation. Each already maps writable and executable pages for Linux processes and has `codeChanged`.
- **The web host and the namespace kernel:** the same rule and the same capability, on hcpu.

## Security

- **The host.** Nothing new is reachable. Guest code runs at the guest's privilege whether it came from a file or was written at run time, and each engine already runs code that Linux processes generate.
- **hcpu.** Its translations of a page are dropped when the page is flushed or written, by the mechanism Linux processes' mappings use; a stale translation would be a correctness bug in the guest, not an escape.
- **The guest.** A 9front program that calls `segflush` on memory an attacker can write gives up W^X for the chunks it flushed. That's the program's decision, as on 9front; `SG_NOEXEC` and the stack's rule limit it, and a machine without `mem.codegen` doesn't allow it at all.
- **The capability is one-way.** A guest can't turn it on: it's the machine's policy, and narrowing only turns it off.
- **Guest input.** `va` and `len` are checked for wraparound and against the segments, as now.

## Done criteria

Integration cases, tagged `[exec-segments]`, which run on every engine built in for the host and its architecture; the first three build a C fixture in the guest (`tests/fixtures/segs/jit.c`, `named.c`):

- [x] `test "a 9front program builds a function at run time and calls it [exec-segments]"`. One fixture, one line of output for each of:
  - code written to the data segment faults before `segflush` and runs after it, in an `rfork` child, and memory in another chunk doesn't;
  - a new image started with `exec` can't run what was at the flushed address;
  - `segflush` on the stack succeeds and the stack still isn't executable;
  - code written to a `memory` segment runs after `segflush`, and an `SG_NOEXEC` segment's doesn't;
  - code rewritten and flushed again runs as rewritten;
  - sixteen small flushes in one chunk each run;
  - an `RFMEM` sibling in guest code runs what another flushed.
- [x] `test "a read-only segment flushed is executable and still not writable [exec-segments]"`: a named segment filled through `data` and attached `SG_RONLY`.
- [x] `test "under the tight profile segflush succeeds and the code faults, and --codegen allows it [exec-segments]"`
- [x] `test "a plan's codegen line is printed and read back [exec-segments]"`

Unit tests:

- [x] `test "addExec marks a label's pages in a range, and whole-chunk ranges leave one mapping [exec-segments]"` (`src/kern/mm.zig`): many flushes in one chunk leave one mapping.
- [x] `test "codegen is on by default and off under tight, and narrowing only turns it off [exec-segments]"` (`src/policy.zig`)

`zig build integration -Dweb` runs the integration cases on the web host.

[segattach](epoch-0/segattach.md)'s case "executing from an attached segment posts an exec fault" still passes.

## Implementation

1. `Policy.codegen`, the profiles' defaults, the flags, the plan line, `narrow`, and `--print`.
2. `Space.segflush`: widen the span to chunks, clip it to each segment, and add execute permission, skipping the stack and `SG_NOEXEC` segments. Keep `SG_NOEXEC` in the segment's label.
3. The exec-fault retry for a sibling with a stale TLB entry, on the hypervisor engines: the machine's fault loop already re-enters on a fault its `Mm` permits, so this is a case (the `RFMEM` sibling) and no new code.
4. The cases, [spec/kernel.md](../spec/kernel.md)'s `segattach` row and `segflush`, [spec/sandbox.md](../spec/sandbox.md)'s capability table, profiles, and plan lines, and MANUAL.md.

## Open issues

- **Linux processes under `tight`.** They keep writable and executable mappings there, so a 9front process in a tight machine that can reach a Linux program can still generate code by running it. Refusing `PROT_WRITE` with `PROT_EXEC` under `tight` would close that and would stop node and other JITs running there, which they do today. It's left for a proposal of its own.
