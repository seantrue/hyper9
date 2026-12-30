//! Named segments (design/named-segments.md): the memory behind 9front's
//! segment device, `#g` (src/kern/dev/segment.zig), which calls this file
//! for the calling process's machine, and behind segattach of a segment's
//! name (src/abi/plan9/syscall.zig).
//!
//! A segment is a name, an owner and a mode, and once its `ctl` has been
//! given `va address length`, a span of addresses and the pages for it:
//! one set of chunk pages (mm.Pages) for each chunk the span touches,
//! held by this table and by every address space that attaches the
//! segment, as a System V segment's are (src/abi/linux/sysvshm.zig). The
//! pages are the engine's, counted once against the machine's memory
//! however many processes attach them. Removing a segment takes its name
//! away; its pages go when no address space has it attached.
//!
//! Segments belong to a machine (`keyOf`): machines in one host process,
//! and a child machine and its parent, don't see each other's.

const std = @import("std");
const engine = @import("engine.zig");
const kern = @import("kern.zig");
const kmm = @import("kern/mm.zig");
const aout = @import("abi/plan9/aout.zig");
const Machine = @import("machine.zig").Machine;

const page = engine.page_size;
const chunk = kmm.chunk_size;

/// As 9front's device: at most this many segments in a machine.
pub const max_segs = 100;
/// A name is a class name to segattach, which holds 27 bytes of one.
pub const max_name = 27;

pub const Seg = struct {
    id: u32,
    key: usize,
    eng: engine.Engine,
    name_buf: [max_name]u8 = undefined,
    name_len: u8 = 0,
    owner_buf: [max_name]u8 = undefined,
    owner_len: u8 = 0,
    mode: u32,
    /// The span, once `va` is written: [va, va+len), whole pages.
    va: u64 = 0,
    len: u64 = 0,
    /// The pages of each chunk from the one holding `va`.
    pages: []*kmm.Pages = &.{},
    /// Taken out of the directory: no walk or segattach finds it, and it
    /// goes with the last detach.
    removed: bool = false,

    pub fn name(s: *const Seg) []const u8 {
        return s.name_buf[0..s.name_len];
    }

    pub fn owner(s: *const Seg) []const u8 {
        return s.owner_buf[0..s.owner_len];
    }

    fn base(s: *const Seg) u64 {
        return s.va - s.va % chunk;
    }
};

const gpa = @import("web.zig").gpa;
var mutex: std.atomic.Mutex = .unlocked;
var table: std.ArrayList(*Seg) = .empty;
var next_id: u32 = 0;

fn lock() void {
    while (!mutex.tryLock()) std.atomic.spinLoopHint();
}

fn unlock() void {
    mutex.unlock();
}

pub const Error = error{
    /// "file already exists"
    Exists,
    /// "file does not exist"
    NotFound,
    /// "bad arg in system call"
    BadArg,
    /// "device or object already in use"
    InUse,
    /// "permission denied"
    Perm,
    /// "virtual memory allocation failed"
    NoVmem,
    /// "segment not yet allocated"
    NotAllocated,
    /// "too many segments"
    TooMany,
};

pub fn errorString(e: Error) []const u8 {
    return switch (e) {
        error.Exists => "file already exists",
        error.NotFound => "file does not exist",
        error.BadArg => "bad arg in system call",
        error.InUse => "device or object already in use",
        error.Perm => "permission denied",
        error.NoVmem => "virtual memory allocation failed",
        error.NotAllocated => "segment not yet allocated",
        error.TooMany => "too many segments",
    };
}

fn byId(key: usize, id: u32) ?*Seg {
    for (table.items) |s| if (s.id == id and s.key == key) return s;
    return null;
}

fn byName(key: usize, nm: []const u8) ?*Seg {
    for (table.items) |s| if (s.key == key and !s.removed and std.mem.eql(u8, s.name(), nm)) return s;
    return null;
}

/// Whether `nm` can name a segment: a file name that fits a class name,
/// and not one of segattach's classes, which it would hide.
pub fn validName(nm: []const u8) bool {
    if (nm.len == 0 or nm.len > max_name) return false;
    if (std.mem.eql(u8, nm, ".") or std.mem.eql(u8, nm, "..")) return false;
    if (std.mem.eql(u8, nm, "shared") or std.mem.eql(u8, nm, "memory")) return false;
    for (nm) |ch| if (ch <= ' ' or ch == '/' or ch == 0x7f) return false;
    return true;
}

/// Makes a segment with no span yet. Returns its id.
pub fn create(key: usize, eng: engine.Engine, nm: []const u8, own: []const u8, mode: u32) Error!u32 {
    if (!validName(nm)) return error.BadArg;
    lock();
    defer unlock();
    if (byName(key, nm) != null) return error.Exists;
    var n: usize = 0;
    for (table.items) |s| if (s.key == key and !s.removed) {
        n += 1;
    };
    if (n >= max_segs) return error.TooMany;
    const s = gpa.create(Seg) catch return error.NoVmem;
    next_id +%= 1;
    if (next_id == 0) next_id = 1;
    s.* = .{ .id = next_id, .key = key, .eng = eng, .mode = mode & 0o777 };
    s.name_len = @intCast(nm.len);
    @memcpy(s.name_buf[0..nm.len], nm);
    s.owner_len = @intCast(@min(own.len, max_name));
    @memcpy(s.owner_buf[0..s.owner_len], own[0..s.owner_len]);
    table.append(gpa, s) catch {
        gpa.destroy(s);
        return error.NoVmem;
    };
    return s.id;
}

/// The span `va address length` names, as 9front rounds it: the address
/// down to a page and the end up. It must be where segattach allows a
/// segment in `lay`.
pub fn span(lay: aout.Layout, va_in: u64, len_in: u64) Error!struct { va: u64, len: u64 } {
    const end = std.math.add(u64, va_in, len_in) catch return error.BadArg;
    if (end > std.math.maxInt(u64) - page) return error.BadArg;
    const va = std.mem.alignBackward(u64, va_in, page);
    const top = std.mem.alignForward(u64, end, page);
    if (va == 0 or top <= va or top > lay.ustktop) return error.BadArg;
    if (top - va > lay.seg_max) return error.BadArg;
    return .{ .va = va, .len = top - va };
}

/// ctl's `va`: sets the span, once, and allocates its pages, zeroed.
pub fn setVa(key: usize, id: u32, lay: aout.Layout, va_in: u64, len_in: u64) Error!void {
    const sp = try span(lay, va_in, len_in);
    lock();
    defer unlock();
    const s = byId(key, id) orelse return error.NotFound;
    if (s.len != 0) return error.InUse;
    const lo = sp.va - sp.va % chunk;
    const hi = std.mem.alignForward(u64, sp.va + sp.len, chunk);
    const n: usize = @intCast((hi - lo) / chunk);
    const pages = gpa.alloc(*kmm.Pages, n) catch return error.NoVmem;
    var made: usize = 0;
    errdefer {
        for (pages[0..made]) |p| {
            s.eng.freePages(p.mem);
            gpa.destroy(p);
        }
        gpa.free(pages);
    }
    while (made < n) : (made += 1) {
        const mem = s.eng.allocPages(kmm.pages_per_chunk) catch return error.NoVmem;
        @memset(mem, 0);
        const p = gpa.create(kmm.Pages) catch {
            s.eng.freePages(mem);
            return error.NoVmem;
        };
        p.* = .{ .mem = mem, .refs = .init(1), .file = s, .release = released };
        pages[made] = p;
    }
    s.va = sp.va;
    s.len = sp.len;
    s.pages = pages;
}

/// Reads or writes the segment's bytes at `off`, as `data` does. A read
/// at or past the end is 0 bytes; a write that reaches past it fails.
pub fn io(key: usize, id: u32, buf: []u8, off: u64, write: bool) Error!usize {
    lock();
    const s = byId(key, id) orelse {
        unlock();
        return error.NotFound;
    };
    if (s.len == 0) {
        unlock();
        return error.NotAllocated;
    }
    const pages = s.pages;
    const len = s.len;
    const skew = s.va - s.base();
    // The copy is made outside the lock, with a reference to each chunk
    // held, so a remove meanwhile can't free them.
    for (pages) |pg| _ = pg.refs.fetchAdd(1, .acq_rel);
    unlock();
    defer for (pages) |pg| drop(pg);
    if (off >= len) return if (write) error.BadArg else 0;
    if (write and buf.len > len - off) return error.BadArg;
    const n: usize = @intCast(@min(buf.len, len - off));
    var done: usize = 0;
    while (done < n) {
        const at = skew + off + done;
        const pg = pages[@intCast(at / chunk)];
        const o: usize = @intCast(at % chunk);
        const m = @min(n - done, chunk - o);
        if (write) @memcpy(pg.mem[o..][0..m], buf[done..][0..m]) else @memcpy(buf[done..][0..m], pg.mem[o..][0..m]);
        done += m;
    }
    return n;
}

/// What segattach needs of a segment: its span, and its chunks' pages
/// with a reference to each, which the caller gives to the address space
/// or drops (`drop`).
pub const Attach = struct { va: u64, len: u64, pages: []*kmm.Pages };

/// Whether the calling machine has a segment `nm`, for segattach to look
/// among the segments before the classes.
pub fn exists(key: usize, nm: []const u8) bool {
    lock();
    defer unlock();
    return byName(key, nm) != null;
}

/// The segment `nm` for segattach by `user`, who needs read permission,
/// and write permission too unless `ronly`.
pub fn attach(key: usize, nm: []const u8, user: []const u8, ronly: bool) Error!Attach {
    lock();
    defer unlock();
    const s = byName(key, nm) orelse return error.NotFound;
    const bits: u32 = if (std.mem.eql(u8, user, s.owner())) s.mode >> 6 else s.mode;
    const need: u32 = if (ronly) 4 else 6;
    if (bits & need != need) return error.Perm;
    if (s.len == 0) return error.NotAllocated;
    for (s.pages) |pg| _ = pg.refs.fetchAdd(1, .acq_rel);
    return .{ .va = s.va, .len = s.len, .pages = s.pages };
}

/// Takes the segment out of the directory, and frees it if nothing has
/// it attached.
pub fn remove(key: usize, id: u32) Error!void {
    lock();
    const s = byId(key, id) orelse {
        unlock();
        return error.NotFound;
    };
    if (s.removed) {
        unlock();
        return error.NotFound;
    }
    s.removed = true;
    if (attached(s)) {
        unlock();
        return;
    }
    unlist(s);
    unlock();
    free(s);
}

pub fn setMode(key: usize, id: u32, mode: u32) Error!void {
    lock();
    defer unlock();
    const s = byId(key, id) orelse return error.NotFound;
    s.mode = mode & 0o777;
}

pub const Info = struct {
    id: u32,
    name_buf: [max_name]u8,
    name_len: u8,
    owner_buf: [max_name]u8,
    owner_len: u8,
    mode: u32,
    va: u64,
    len: u64,
    removed: bool,
};

fn info(s: *const Seg) Info {
    return .{ .id = s.id, .name_buf = s.name_buf, .name_len = s.name_len, .owner_buf = s.owner_buf, .owner_len = s.owner_len, .mode = s.mode, .va = s.va, .len = s.len, .removed = s.removed };
}

/// The machine's `i`th segment still in the directory.
pub fn nth(key: usize, i: usize) ?Info {
    lock();
    defer unlock();
    var n: usize = 0;
    for (table.items) |s| if (s.key == key and !s.removed) {
        if (n == i) return info(s);
        n += 1;
    };
    return null;
}

pub fn stat(key: usize, id: u32) ?Info {
    lock();
    defer unlock();
    return info(byId(key, id) orelse return null);
}

/// What a machine's segments are kept under: its engine's id, which is
/// the machine's own even when it shares an engine with its parent.
pub fn keyOf(eng: engine.Engine) usize {
    return eng.id();
}

/// `forget`, for the machine with engine `eng`.
pub fn forgetEngine(eng: engine.Engine) void {
    forget(keyOf(eng));
}

/// Drops a machine's segments, as it ends. One still attached somewhere
/// is only taken out of the table; the last detach frees it.
pub fn forget(key: usize) void {
    var gone: std.ArrayList(*Seg) = .empty;
    defer gone.deinit(gpa);
    lock();
    var i: usize = 0;
    while (i < table.items.len) {
        const s = table.items[i];
        if (s.key != key) {
            i += 1;
            continue;
        }
        s.removed = true;
        if (attached(s)) {
            i += 1;
            continue;
        }
        _ = table.swapRemove(i);
        gone.append(gpa, s) catch {};
    }
    unlock();
    for (gone.items) |s| free(s);
}

/// Whether an address space holds one of the segment's chunks, or a
/// call to `released` is still owed for one. Under the lock.
fn attached(s: *const Seg) bool {
    // Every chunk's references before calls owed, as in `released`.
    for (s.pages) |q| if (q.refs.load(.acquire) != 1) return true;
    return owed(s);
}

fn owed(s: *const Seg) bool {
    for (s.pages) |q| if (q.pending.load(.acquire) != 0) return true;
    return false;
}

fn unlist(s: *Seg) void {
    for (table.items, 0..) |x, i| if (x == s) {
        _ = table.swapRemove(i);
        return;
    };
}

fn free(s: *Seg) void {
    for (s.pages) |p| {
        s.eng.freePages(p.mem);
        gpa.destroy(p);
    }
    gpa.free(s.pages);
    gpa.destroy(s);
}

/// Drops a reference to one of a segment's chunks taken outside any Mm
/// (`attach`'s, for chunks that weren't mapped, and `io`'s), freeing the
/// segment if that was the last hold on a removed one.
pub fn drop(p: *kmm.Pages) void {
    _ = p.pending.fetchAdd(1, .acq_rel);
    _ = p.refs.fetchSub(1, .acq_rel);
    released(p);
}

/// Pages.release: an address space let go of one of the segment's chunks.
fn released(p: *kmm.Pages) void {
    const s: *Seg = @ptrCast(@alignCast(p.file.?));
    lock();
    _ = p.pending.fetchSub(1, .acq_rel);
    if (!s.removed or owed(s)) {
        unlock();
        return;
    }
    for (s.pages) |q| if (q.refs.load(.acquire) != 1) {
        unlock();
        return;
    };
    // A detach that dropped its reference after `owed` looked still
    // owes its call, which frees the segment (`mm.lastRelease`).
    if (owed(s)) {
        unlock();
        return;
    }
    unlist(s);
    unlock();
    free(s);
}

// The device's calls (src/kern/dev/segment.zig), for the calling process.

fn setErr(err: [*]u8, msg: []const u8) c_int {
    const n = @min(msg.len, kern.ERRMAX - 1);
    @memcpy(err[0..n], msg[0..n]);
    err[n] = 0;
    return -1;
}

fn fill(i: Info, name_out: [*]u8, owner_out: [*]u8, mode: *c_uint, allocated: *c_int) void {
    @memcpy(name_out[0..i.name_len], i.name_buf[0..i.name_len]);
    name_out[i.name_len] = 0;
    @memcpy(owner_out[0..i.owner_len], i.owner_buf[0..i.owner_len]);
    owner_out[i.owner_len] = 0;
    mode.* = i.mode;
    allocated.* = @intFromBool(i.len != 0);
}

/// The caller's machine's `i`th segment: its id, or -1. The name and
/// owner buffers hold `max_name + 1` bytes.
fn h9_seg_nth(i: c_int, name_out: [*]u8, owner_out: [*]u8, mode: *c_uint, allocated: *c_int) callconv(.c) i64 {
    const caller = Machine.Caller.current() orelse return -1;
    if (i < 0) return -1;
    const x = nth(keyOf(caller.machine().engine), @intCast(i)) orelse return -1;
    fill(x, name_out, owner_out, mode, allocated);
    return x.id;
}

fn h9_seg_stat(id: c_ulong, name_out: [*]u8, owner_out: [*]u8, mode: *c_uint, allocated: *c_int) callconv(.c) c_int {
    const caller = Machine.Caller.current() orelse return -1;
    const x = stat(keyOf(caller.machine().engine), @intCast(id)) orelse return -1;
    fill(x, name_out, owner_out, mode, allocated);
    return 0;
}

fn h9_seg_create(nm: [*:0]const u8, own: [*:0]const u8, mode: c_uint, err: [*]u8) callconv(.c) i64 {
    const caller = Machine.Caller.current() orelse return setErr(err, "not an h9 process");
    const id = create(keyOf(caller.machine().engine), caller.machine().engine, std.mem.span(nm), std.mem.span(own), mode) catch |e| return setErr(err, errorString(e));
    return id;
}

fn h9_seg_remove(id: c_ulong, err: [*]u8) callconv(.c) c_int {
    const caller = Machine.Caller.current() orelse return setErr(err, "not an h9 process");
    remove(keyOf(caller.machine().engine), @intCast(id)) catch |e| return setErr(err, errorString(e));
    return 0;
}

fn h9_seg_setmode(id: c_ulong, mode: c_uint, err: [*]u8) callconv(.c) c_int {
    const caller = Machine.Caller.current() orelse return setErr(err, "not an h9 process");
    setMode(keyOf(caller.machine().engine), @intCast(id), mode) catch |e| return setErr(err, errorString(e));
    return 0;
}

/// A write to ctl: `va address length [sticky]`.
fn h9_seg_ctl(id: c_ulong, buf: [*]const u8, n: c_long, err: [*]u8) callconv(.c) c_int {
    const caller = Machine.Caller.current() orelse return setErr(err, "not an h9 process");
    const lay = caller.layout() orelse return setErr(err, "not a 9front process");
    var it = std.mem.tokenizeAny(u8, buf[0..@intCast(@max(n, 0))], " \t\r\n");
    const cmd = it.next() orelse return setErr(err, errorString(error.BadArg));
    if (!std.mem.eql(u8, cmd, "va")) return setErr(err, errorString(error.BadArg));
    const va = std.fmt.parseInt(u64, it.next() orelse return setErr(err, errorString(error.BadArg)), 0) catch return setErr(err, errorString(error.BadArg));
    const len = std.fmt.parseInt(u64, it.next() orelse return setErr(err, errorString(error.BadArg)), 0) catch return setErr(err, errorString(error.BadArg));
    if (it.next()) |attr| {
        // A guest has no physical addresses to fix. sticky is what every
        // segment here already is: allocated at once, and never swapped.
        if (std.mem.eql(u8, attr, "fixed")) return setErr(err, errorString(error.Perm));
        if (!std.mem.eql(u8, attr, "sticky")) return setErr(err, errorString(error.BadArg));
        if (it.next() != null) return setErr(err, errorString(error.BadArg));
    }
    setVa(keyOf(caller.machine().engine), @intCast(id), lay, va, len) catch |e| return setErr(err, errorString(e));
    return 0;
}

/// ctl's text, `va 0xADDRESS 0xLENGTH\n`, into `out` (64 bytes): its
/// length, or -1.
fn h9_seg_ctltext(id: c_ulong, out: [*]u8, err: [*]u8) callconv(.c) c_int {
    const caller = Machine.Caller.current() orelse return setErr(err, "not an h9 process");
    const x = stat(keyOf(caller.machine().engine), @intCast(id)) orelse return setErr(err, errorString(error.NotFound));
    if (x.len == 0) return setErr(err, errorString(error.NotAllocated));
    const t = std.fmt.bufPrint(out[0..64], "va 0x{x} 0x{x}\n", .{ x.va, x.len }) catch return setErr(err, errorString(error.BadArg));
    return @intCast(t.len);
}

fn h9_seg_io(id: c_ulong, buf: [*]u8, n: c_long, off: i64, write: c_int, err: [*]u8) callconv(.c) i64 {
    const caller = Machine.Caller.current() orelse return setErr(err, "not an h9 process");
    if (n < 0 or off < 0) return setErr(err, errorString(error.BadArg));
    const r = io(keyOf(caller.machine().engine), @intCast(id), buf[0..@intCast(n)], @intCast(off), write != 0) catch |e| return setErr(err, errorString(e));
    return @intCast(r);
}

comptime {
    if (kern.available) {
        @export(&h9_seg_nth, .{ .name = "h9_seg_nth" });
        @export(&h9_seg_stat, .{ .name = "h9_seg_stat" });
        @export(&h9_seg_create, .{ .name = "h9_seg_create" });
        @export(&h9_seg_remove, .{ .name = "h9_seg_remove" });
        @export(&h9_seg_setmode, .{ .name = "h9_seg_setmode" });
        @export(&h9_seg_ctl, .{ .name = "h9_seg_ctl" });
        @export(&h9_seg_ctltext, .{ .name = "h9_seg_ctltext" });
        @export(&h9_seg_io, .{ .name = "h9_seg_io" });
    }
}

const testing = std.testing;

test "a name is a file name that fits a class and isn't one [named-segments]" {
    try testing.expect(validName("counter"));
    try testing.expect(validName("a.b-c_9"));
    try testing.expect(!validName(""));
    try testing.expect(!validName("."));
    try testing.expect(!validName(".."));
    try testing.expect(!validName("a/b"));
    try testing.expect(!validName("a b"));
    try testing.expect(!validName("shared"));
    try testing.expect(!validName("memory"));
    try testing.expect(validName(&@as([max_name]u8, @splat('x'))));
    try testing.expect(!validName(&@as([max_name + 1]u8, @splat('x'))));
}

test "a span rounds as 9front's and stays where segattach allows [named-segments]" {
    const lay = aout.layout(.arm64);
    // The address rounds down to a page and the end up.
    const a = try span(lay, 0x10000ff0, 0x20);
    try testing.expectEqual(@as(u64, 0x10000000), a.va);
    try testing.expectEqual(@as(u64, 2 * page), a.len);
    try testing.expectError(error.BadArg, span(lay, 0, page));
    try testing.expectError(error.BadArg, span(lay, 0x800, 0x100)); // rounds to page 0
    try testing.expectError(error.BadArg, span(lay, 0x10000000, 0));
    try testing.expectError(error.BadArg, span(lay, lay.ustktop - page, 2 * page));
    try testing.expectError(error.BadArg, span(lay, 0x10000000, lay.seg_max + page));
    try testing.expectError(error.BadArg, span(lay, 0x10000000, std.math.maxInt(u64)));
    _ = try span(lay, lay.ustktop - page, page);
}

test "the table: create, find, permission, remove [named-segments]" {
    const key = 0x7e57;
    defer forget(key);
    const id = try create(key, undefined, "t1", "glenda", 0o640);
    try testing.expectError(error.Exists, create(key, undefined, "t1", "glenda", 0o600));
    try testing.expectError(error.BadArg, create(key, undefined, "memory", "glenda", 0o600));
    try testing.expect(exists(key, "t1"));
    // Another machine doesn't see it, and can have its own.
    try testing.expect(!exists(key + 1, "t1"));
    try testing.expectEqual(@as(?Info, null), nth(key + 1, 0));

    const x = nth(key, 0).?;
    try testing.expectEqual(id, x.id);
    try testing.expectEqualStrings("t1", x.name_buf[0..x.name_len]);
    try testing.expectEqualStrings("glenda", x.owner_buf[0..x.owner_len]);
    try testing.expectEqual(@as(u32, 0o640), x.mode);
    try testing.expectEqual(@as(?Info, null), nth(key, 1));

    // The mode is checked before the span: the owner reads and writes,
    // anyone else has the other bits, which here are none.
    try testing.expectError(error.NotAllocated, attach(key, "t1", "glenda", false));
    try testing.expectError(error.Perm, attach(key, "t1", "ken", true));
    try setMode(key, id, 0o444);
    try testing.expectError(error.Perm, attach(key, "t1", "glenda", false));
    try testing.expectError(error.NotAllocated, attach(key, "t1", "ken", true));
    var buf: [4]u8 = undefined;
    try testing.expectError(error.NotAllocated, io(key, id, &buf, 0, false));

    try remove(key, id);
    try testing.expect(!exists(key, "t1"));
    try testing.expectError(error.NotFound, remove(key, id));
    try testing.expectError(error.NotFound, attach(key, "t1", "glenda", true));
    // The name is free again.
    _ = try create(key, undefined, "t1", "glenda", 0o600);
}

test "a machine holds at most max_segs segments [named-segments]" {
    const key = 0x7e58;
    defer forget(key);
    var nb: [8]u8 = undefined;
    for (0..max_segs) |i| _ = try create(key, undefined, try std.fmt.bufPrint(&nb, "s{d}", .{i}), "glenda", 0o600);
    try testing.expectError(error.TooMany, create(key, undefined, "more", "glenda", 0o600));
}
