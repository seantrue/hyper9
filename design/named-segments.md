---
slug: named-segments
title: Named segments in the segment device
status: draft
created: 2026-12-28
authors: [seantrue]
depends: []
areas: [kern, plan9, tests]
branch: [py9-fixes]
---

# Proposal: Named segments in the segment device

## Abstract

Add 9front's segment device, `#g` ([segment(3)](https://github.com/9front/9front/blob/602faae9a52f342a40b086d10b23c71c82dd52d7/sys/man/3/segment)): memory segments with names, which processes that aren't related can attach with `segattach`. A segment is made with `mkdir` in the device, given an address and a length through its `ctl` file, read and written through its `data` file, and attached by naming its directory as `segattach`'s class. It gives 9front programs shared memory by name, which is what a POSIX layer needs for `shm_open` and what Python's `multiprocessing.shared_memory` and shared ctypes for spawned children are built on.

## Background

[segattach](epoch-0/segattach.md) serves `segattach` for the two classes every 9front system has, `shared` and `memory`, and left `#g` out: "It would be a proposal of its own if something needs it." A `shared` segment is anonymous. Only the attacher's descendants can have it, by inheriting it across `rfork`. Two processes that start separately, or a parent and a child it starts with `exec` after the segment's attacher is gone, have no way to share memory.

### What needs it

- **POSIX shared memory.** A C runtime for 9front that offers `shm_open` and `mmap(MAP_SHARED)` of it has nothing to build them on. The CPython 3.14 port in `claude-debug/` has no `_posixshmem` module for this reason, and 20 tests of shared ctypes with the `spawn` start method fail: the child is a new program and can't inherit the parent's `shared` segment at the address its pointers expect.
- **Programs written for 9front that use `#g`.** In the pinned userland that is `vmx`, which h9 can't run for other reasons, so this proposal isn't justified by the tree's own programs.

### 9front's device

From the pinned revision (`602faae9`), `port/devsegment.c` and `port/segment.c`:

| Name | Behaviour |
| --- | --- |
| `#g` | A directory of segments. `create` with `DMDIR` makes one, owned by the creator, with the mode given. `remove` of the directory takes it off the list; the memory lives until the last process that has it attached exits or detaches. |
| `#g/name/ctl` | Write `va address length [fixed or sticky]` once: the address is rounded down to a page and the length up. Read returns `va 0xADDRESS 0xLENGTH`. Before the write, a read fails with "segment not yet allocated". `fixed` (physically contiguous) and `sticky` (allocated at once, never swapped) are the hostowner's only. |
| `#g/name/data` | Reads and writes the segment's bytes at the file offset. Opening it before `va` fails. |
| `segattach(attr, name, va, len)` | `segattach` asks the device first (`_globalsegattach`), then the classes. `va` and `len` are ignored: the segment sits at its own address in every process. The caller needs the access an `ORDWR` open of `data` needs. |

### h9 today

A 9front process's segments are mappings in its `Mm` (`src/kern/mm.zig`), labelled with their kind and slot (`src/segment.zig`). A `shared` segment is a shared mapping: its pages are overlays that every address space holding the mapping refers to, counted once against `--memory`, and freed when the last one lets go. Nothing holds a shared mapping's pages except an address space.

## Proposal

### The device

A native device `#g`, `src/kern/dev/segment.zig`, one table per machine, kept on the host side in `src/namedseg.zig`.

- **Top directory.** Lists the segments. `create` with `DMDIR` adds one, with the creator as owner and the mode given; the name follows the rules for a file name and is at most 27 bytes, as a class name is. The names `shared` and `memory` are refused with `Ebadarg`, since they'd hide the classes. A plain file can't be created there. `remove` unlists the segment. `wstat` changes the mode, for the owner, and nothing else.
- **`ctl`.** `va address length` sets the span once, rounded as 9front rounds it. The span must lie where `segattach` allows an attached segment for the architecture's layout (not at 0, below `USTKTOP`, at most `SEGMAXSIZE`), or the write fails with `Ebadarg`. A second `va` fails with `Einuse`. `fixed` fails with `Eperm`: a guest has no physical addresses to fix. `sticky` is accepted and means what it does without it: every segment's pages are allocated at the `va` write, and h9 doesn't swap. Reading returns `va 0x%lux 0x%lux` and a newline, or fails with "segment not yet allocated".
- **`data`.** Reads and writes the segment's bytes, bounded by its length; a read past the end returns 0 and a write past it fails with `Ebadarg`. The kernel reads and writes the pages itself. 9front runs a kernel process that attaches the segment to do it; h9's kernel reaches guest pages without an address space.
- **Lifetime.** The table's entry and each attachment hold a reference. The pages are freed when the segment has been removed and the last address space has detached it. A segment that is never removed lives until the machine ends.

### The memory

A named segment is a shared mapping that the device, not an address space, creates: the pages of each 64 KB chunk its span touches, with a reference of its own, as a System V segment's are. They're allocated, zeroed, when `va` is written, as a `shared` segment's are when it's attached, so running out is an error from that write (`Enovmem`) and not a fault later. They count once against `--memory` however many processes attach the segment. Its chunks hold nothing else, so a process with something of its own in one of them can't attach it (`Esoverlap`).

### `segattach`

`segattach` looks the class up in the machine's `#g` table first, then among `shared` and `memory`, as 9front does. For a named segment:

1. The caller needs read and write permission on the segment by its owner and mode, or the call fails with `Eperm`. With `SG_RONLY` it needs read permission only, and the mapping is read-only.
2. `va` and `len` are ignored. A segment with no `va` yet fails with "segment not yet allocated".
3. The span must not overlap the caller's text, data up to its break, stack, or other segments, or the call fails with `Esoverlap`. Data's headroom is trimmed as for any attached segment.
4. It takes one of the caller's five slots, or fails with `Enovmem`.
5. It returns the segment's address.

After that it behaves as a `shared` segment does: `rfork` children have the same pages, `exec` keeps it unless `SG_CEXEC` was given, `segdetach` lets go of it, `segfree` zeroes a span for everyone, and `/proc/n/segment` lists it as `Shared`. `segbrk` on it fails with `Einuse`: its length is the device's.

### The namespace

`#g` isn't bound anywhere by default, as on 9front. A program binds it (`bind -c '#g' /mnt/segment`) or names it directly. `segattach` finds a segment by name in the machine's table whatever the caller's namespace holds, as 9front's does.

## Rationale

**Follow 9front's device, not a new interface.** A POSIX layer could be given something smaller, such as a `segattach` class that takes a name. But the device exists, programs and manual pages describe it, and a runtime written against it works on 9front too.

**Lookup before the classes.** A segment named `shared` or `memory` hides the class for every process in the machine. 9front has the same hazard and the same order. Reversing the order would make such a segment unattachable, which is harmless, but a program that works on one system and not the other is worse. The device refuses to create those two names, which 9front doesn't; this is the one deliberate difference, and it costs a program nothing.

**Pages on first touch.** `sticky` on 9front allocates at once. h9's `shared` class does too, for exact accounting, and that made a 32 MB segment cost 32 MB untouched. A named segment is usually sized for the largest use, so it's allocated as it's touched.

**Not for Linux processes.** A Linux process has `/dev/shm` and `mmap`. Attaching `#g` segments there would need a new call. If something needs memory shared between a Linux and a 9front process, that's another proposal.

**No hostowner rule.** 9front limits `fixed` and `sticky` to the hostowner because they pin physical memory. Here `fixed` doesn't exist and `sticky` pins nothing more than any segment does: `--memory` is the limit.

## Compatibility

- **Programs:** `#g` exists. A program that probed for it and fell back finds it.
- **`segattach`:** a class that isn't `shared` or `memory` was always `Ebadarg`; it's now looked up as a segment name first, and is `Ebadarg` if there's none.
- **CLI, `Machine.Options`, engines, sandbox defaults, the root tree, `third_party/`:** unchanged. `seg` in the root tree attaches a named segment as it does on 9front.
- **The web host and the namespace kernel:** the device is the kernel's own, so it's there on every host.

## Security

- **Nothing outside the machine.** The pages are guest pages from the machine's allocator, counted against `--memory`. Machines in one host process never see each other's table.
- **Between processes in a machine.** A segment is shared with whoever its owner and mode allow, checked at `segattach` and at the open of `data` and `ctl`. All of a machine's 9front processes run as one user today, so the mode separates nothing yet; it's kept so it means something if that changes.
- **Guest input.** The name, address, and length are guest values: checked for length, wraparound, and the layout's limits before anything is mapped. `data` offsets are bounded by the length.
- **Memory.** A guest can create segments until `--memory` is used, as it can with `brk`. The table itself is bounded: at most 100 segments, as 9front's is.
- **Never executable,** as other attached segments, unless [exec-segments](exec-segments.md) changes that for all of them.

## Done criteria

Integration cases, tagged `[named-segments]`:

- [x] `test "a named segment is made, sized, written and read through #g [named-segments]"`: the manual page's example in rc, then `cat` of `data` and `ctl`.
- [x] `test "two unrelated processes attach a named segment and see each other's writes [named-segments]"`: a fixture started twice from rc.
- [x] `test "a named segment outlives its creator and its removal [named-segments]"`: attached, then removed from `#g`; the attacher still reads it, and a new `segattach` fails.
- [x] `test "segattach of a named segment ignores va and len and fails on overlap [named-segments]"`
- [x] `test "a named segment is the same pages in a child started with exec [named-segments]"`
- [x] `test "a segment's mode is checked at segattach [named-segments]"`
- [x] `test "ctl refuses a second va, a bad span, and fixed [named-segments]"`
- [x] `test "--memory caps what named segments hold, counted once [named-segments]"`: two processes touch all of one segment under a limit that fits it once.

Unit tests in `src/namedseg.zig`, where the table is, for it (create, remove, permission, the limit) and for `ctl`'s names and range checks:

- [x] `test "the table: create, find, permission, remove [named-segments]"`
- [x] `test "a machine holds at most max_segs segments [named-segments]"`
- [x] `test "a span rounds as 9front's and stays where segattach allows [named-segments]"`
- [x] `test "a name is a file name that fits a class and isn't one [named-segments]"`

A segment's references are its chunks' pages', which need an engine: the integration cases cover them (removal while attached, `--memory`).

## Implementation

1. Give a shared mapping's pages an owner that isn't an address space: reference-counted chunk pages that the device creates and an `Mm` inserts (`Mm.insertShared`, with `Pages.release` to tell the table when one is let go).
2. The device: table, directory, `ctl`, `data`.
3. `segattach`'s lookup, permission check, and placement at the segment's address; `segbrk`'s refusal.
4. The cases, [spec/kernel.md](../spec/kernel.md)'s device table and `segattach` row, and MANUAL.md.

## Open issues

- **Checkpoints.** [checkpoint](checkpoint.md) saves address spaces. A named segment with no attachment at the time has to be saved from the table.
- **A default bind.** 9front has none. A POSIX runtime would bind `#g` itself; if that turns out to be every program, `/mnt/segment` could be bound at start.
