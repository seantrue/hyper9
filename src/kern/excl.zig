//! Exclusive-use files (DMEXCL) on devices that have nowhere to keep the
//! bit: the host's files (`#U`) and the environment (`#e`). 9front's file
//! servers let one channel at a time open a file whose mode has DMEXCL,
//! and programs lock with it: create a file with the bit and hold it open,
//! and every other open fails until it's closed. The overlay (`#O`) keeps
//! the bit in its nodes. A host file's mode has no such bit, so the kernel
//! keeps it here, by the file's device and qid, from the create or wstat
//! that sets it until the file is removed, the bit is cleared, or the
//! machine ends. It isn't written to the host: another machine, or this
//! one run again, sees an ordinary file.
const std = @import("std");
const port = @import("port.zig");
const dev = @import("dev.zig");
const c = port.c;
const Chan = c.Chan;
const Error = port.Error;

const Entry = struct {
    used: bool = false,
    dc: u32 = 0,
    devno: u32 = 0,
    path: u64 = 0,
    holder: ?*Chan = null,
};

/// More than this many exclusive files at once and the oldest that nobody
/// holds open is forgotten.
const max = 512;
var tab: [max]Entry = @splat(.{});
var next: usize = 0;
var count: std.atomic.Value(u32) = .init(0);
var lk: std.atomic.Value(bool) = .init(false);

fn lock() void {
    while (lk.swap(true, .acquire)) std.atomic.spinLoopHint();
}

fn unlock() void {
    lk.store(false, .release);
}

/// Whether the chan's device is one this table stands in for.
fn ours(dc: u32) bool {
    return dc == 'U' or dc == 'e';
}

fn find(dc: u32, devno: u32, path: u64) ?*Entry {
    for (&tab) |*e| {
        if (e.used and e.path == path and e.devno == devno and e.dc == dc) return e;
    }
    return null;
}

fn findChan(ch: *const Chan) ?*Entry {
    return find(@intCast(dev.of(ch).dc), @bitCast(ch.dev), ch.qid.path);
}

fn add(ch: *Chan, holder: ?*Chan) void {
    if (findChan(ch)) |e| {
        if (holder != null) e.holder = holder;
        return;
    }
    var n: usize = 0;
    while (n < max) : (n += 1) {
        const e = &tab[(next + n) % max];
        if (e.used and e.holder != null) continue;
        if (!e.used) _ = count.fetchAdd(1, .monotonic);
        e.* = .{ .used = true, .dc = @intCast(dev.of(ch).dc), .devno = @bitCast(ch.dev), .path = ch.qid.path, .holder = holder };
        next = (next + n + 1) % max;
        return;
    }
}

fn drop(e: *Entry) void {
    e.* = .{};
    _ = count.fetchSub(1, .monotonic);
}

/// Before the device's open of `ch`: takes the file for `ch` if it's
/// exclusive, or fails if another channel has it open.
pub fn opening(ch: *Chan) Error!void {
    if (count.load(.monotonic) == 0 or !ours(@intCast(dev.of(ch).dc))) return;
    lock();
    defer unlock();
    const e = findChan(ch) orelse return;
    if (e.holder != null and e.holder != ch) return port.kerror("exclusive use file already open");
    e.holder = ch;
}

/// After the device's open, which may have answered with another chan.
pub fn opened(was: *Chan, now: *Chan) void {
    if (was == now or count.load(.monotonic) == 0) return;
    lock();
    defer unlock();
    for (&tab) |*e| {
        if (e.used and e.holder == was) e.holder = now;
    }
}

/// The open failed, or the chan is closing: lets go of what it holds.
pub fn closed(ch: *Chan) void {
    if (count.load(.monotonic) == 0) return;
    lock();
    defer unlock();
    for (&tab) |*e| {
        if (e.used and e.holder == ch) e.holder = null;
    }
}

/// After a create with `perm`: the new file is exclusive, and open by
/// `ch`, if DMEXCL was asked for.
pub fn created(ch: *Chan, perm: c_uint) void {
    if (perm & c.DMEXCL == 0 or perm & c.DMDIR != 0 or !ours(@intCast(dev.of(ch).dc))) return;
    lock();
    defer unlock();
    add(ch, ch);
}

/// The file `ch` names was removed.
pub fn removed(ch: *Chan) void {
    if (count.load(.monotonic) == 0) return;
    lock();
    defer unlock();
    if (findChan(ch)) |e| drop(e);
}

/// A wstat of `ch` with this mode (~0 for "no change").
pub fn wstat(ch: *Chan, mode: u32) void {
    if (mode == ~@as(u32, 0) or !ours(@intCast(dev.of(ch).dc)) or ch.qid.type & c.QTDIR != 0) return;
    lock();
    defer unlock();
    if (mode & c.DMEXCL != 0) {
        add(ch, null);
    } else if (findChan(ch)) |e| drop(e);
}

/// Whether a file is exclusive, for stat.
pub fn has(dc: u32, devno: u32, path: u64) bool {
    if (count.load(.monotonic) == 0 or !ours(dc)) return false;
    lock();
    defer unlock();
    return find(dc, devno, path) != null;
}
