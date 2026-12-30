//! 9front's segment device, #g (segment(3), design/named-segments.md):
//! memory segments with names, which processes that aren't related attach
//! with segattach. A native device (dev.zig's `Native`), built only into
//! h9's own kernel, not the namespace kernel.
//!
//!     #g            the machine's segments; mkdir makes one, rm unlists it
//!     #g/name/ctl   `va address length` sets its span, once; reads give it
//!     #g/name/data  its bytes
//!
//! The segments and their memory are kept by the host side,
//! src/namedseg.zig, which this file calls with a segment's id, for the
//! calling process's machine. The host calls never fail with kernel
//! errors: they return -1 with the error in an ERRMAX buffer, and this
//! file makes it one.
//!
//! It isn't bound anywhere by default, as on 9front: a program binds it
//! (`bind -c '#g' /mnt/segment`) or names it.

const std = @import("std");
const port = @import("../port.zig");
const dev = @import("../dev.zig");
const sysfile = @import("../sysfile.zig");
const c = port.c;
const up = port.up;
const hup = port.hup;
const Error = port.Error;

const Chan = c.Chan;
const Dir = c.Dir;
const Dirtab = c.Dirtab;
const Walkqid = c.Walkqid;
const Qid = c.Qid;

// Implemented by the host side (src/namedseg.zig), for the calling process.
extern fn h9_seg_nth(i: c_int, name: [*]u8, owner: [*]u8, mode: *c_uint, allocated: *c_int) i64;
extern fn h9_seg_stat(id: c_ulong, name: [*]u8, owner: [*]u8, mode: *c_uint, allocated: *c_int) c_int;
extern fn h9_seg_create(name: [*:0]const u8, owner: [*:0]const u8, mode: c_uint, err: [*]u8) i64;
extern fn h9_seg_remove(id: c_ulong, err: [*]u8) c_int;
extern fn h9_seg_setmode(id: c_ulong, mode: c_uint, err: [*]u8) c_int;
extern fn h9_seg_ctl(id: c_ulong, buf: [*]const u8, n: c_long, err: [*]u8) c_int;
extern fn h9_seg_ctltext(id: c_ulong, out: [*]u8, err: [*]u8) c_int;
extern fn h9_seg_io(id: c_ulong, buf: [*]u8, n: c_long, off: i64, write: c_int, err: [*]u8) i64;

const Maxname = 27; // src/namedseg.zig's max_name

const Qtopdir = 0;
const Qsegdir = 1;
const Qctl = 2;
const Qdata = 3;

fn TYPE(q: Qid) c_uint {
    return @as(c_uint, @truncate(q.path)) & 3;
}
fn SEG(q: Qid) c_ulong {
    return @intCast(q.path >> 2);
}
fn QID(id: c_ulong, t: c_uint) i64 {
    return @bitCast(@as(u64, id) << 2 | t);
}

/// A segment as the host side describes it.
const Info = struct {
    name: [Maxname + 1]u8 = undefined,
    owner: [Maxname + 1]u8 = undefined,
    mode: c_uint = 0,
    allocated: c_int = 0,
};

/// The caller must be a machine's process.
fn upmach() Error!void {
    if (hup().mach == null) return port.kerror("not an h9 process");
}

fn topdir(ch: *Chan, dp: *Dir) void {
    var q: Qid = undefined;
    dev.mkqid(&q, Qtopdir, 0, c.QTDIR);
    dev.devdir(ch, q, @constCast("#g"), 0, c.eve, dev.dmdir | 0o777, dp);
}

fn segdir(ch: *Chan, id: c_ulong, x: *Info, dp: *Dir) void {
    var q: Qid = undefined;
    dev.mkqid(&q, QID(id, Qsegdir), 0, c.QTDIR);
    const n = std.mem.sliceTo(&x.name, 0);
    const name: [*]u8 = @ptrCast(&up().genbuf[0]);
    @memcpy(name[0..n.len], n);
    name[n.len] = 0;
    dev.devdir(ch, q, name, 0, ownerp(x), dev.dmdir | @as(c_int, @intCast(x.mode & 0o777)), dp);
}

fn segfile(ch: *Chan, id: c_ulong, t: c_uint, x: *Info, dp: *Dir) void {
    var q: Qid = undefined;
    dev.mkqid(&q, QID(id, t), 0, c.QTFILE);
    dev.devdir(ch, q, @constCast(if (t == Qctl) "ctl" else "data"), 0, ownerp(x), @intCast(x.mode & 0o666), dp);
}

/// devdir keeps the pointers it's given in the Dir, which is read after
/// the gen call returns: the names go in the Proc's genbuf, the segment's
/// in its first half and the owner's in its second.
fn ownerp(x: *const Info) [*c]u8 {
    const half = up().genbuf.len / 2;
    const o = std.mem.sliceTo(&x.owner, 0);
    const dst: [*]u8 = @ptrCast(&up().genbuf[half]);
    @memcpy(dst[0..o.len], o);
    dst[o.len] = 0;
    return dst;
}

fn seggen(ch_: [*c]Chan, name: [*c]u8, tab: [*c]Dirtab, ntab: c_int, s: c_int, dp_: [*c]Dir) callconv(.c) c_int {
    _ = name;
    _ = tab;
    _ = ntab;
    const ch: *Chan = ch_;
    const dp: *Dir = dp_;
    var info_: Info = .{};
    const x = &info_;
    switch (TYPE(ch.qid)) {
        Qtopdir => {
            if (s == c.DEVDOTDOT) {
                topdir(ch, dp);
                return 1;
            }
            const id = h9_seg_nth(s, &x.name, &x.owner, &x.mode, &x.allocated);
            if (id < 0) return -1;
            segdir(ch, @intCast(id), x, dp);
            return 1;
        },
        Qsegdir => {
            if (s == c.DEVDOTDOT) {
                topdir(ch, dp);
                return 1;
            }
            const id = SEG(ch.qid);
            if (s > 1 or h9_seg_stat(id, &x.name, &x.owner, &x.mode, &x.allocated) < 0) return -1;
            segfile(ch, id, if (s == 0) Qctl else Qdata, x, dp);
            return 1;
        },
        else => {
            const id = SEG(ch.qid);
            if (h9_seg_stat(id, &x.name, &x.owner, &x.mode, &x.allocated) < 0) return -1;
            segfile(ch, id, TYPE(ch.qid), x, dp);
            return 1;
        },
    }
}

fn segattach(spec: [*:0]const u8) Error!*Chan {
    if (spec[0] != 0)
        return port.kerror(&port.Ebadspec);
    try upmach();
    const ch = dev.devattach('g', spec);
    dev.mkqid(&ch.qid, Qtopdir, 0, c.QTDIR);
    return ch;
}

fn segwalk(ch: *Chan, nc: ?*Chan, name: [*]const [*:0]const u8, nname: c_int) Error!?*Walkqid {
    try upmach();
    return dev.devwalk(ch, nc, name, nname, null, 0, &seggen);
}

fn segstat(ch: *Chan, db: [*]u8, n: c_int) Error!c_int {
    try upmach();
    // devstat looks for a file among its directory's entries, and makes
    // a directory up: a segment's has its own owner and mode.
    if (TYPE(ch.qid) != Qsegdir)
        return dev.devstat(ch, db, n, null, 0, &seggen);
    var x: Info = .{};
    try info(SEG(ch.qid), &x);
    var d: Dir = undefined;
    segdir(ch, SEG(ch.qid), &x, &d);
    const r = c.convD2M(&d, db, @intCast(n));
    if (r == 0)
        return port.kerror(&port.Ebadarg);
    return @intCast(r);
}

fn info(id: c_ulong, x: *Info) Error!void {
    if (h9_seg_stat(id, &x.name, &x.owner, &x.mode, &x.allocated) < 0)
        return port.kerror(&port.Enonexist);
}

fn segopen(ch: *Chan, omode: c_int) Error!*Chan {
    try upmach();
    var x: Info = .{};
    switch (TYPE(ch.qid)) {
        Qtopdir => {
            if ((omode & 3) != c.OREAD)
                return port.kerror(&port.Eperm);
        },
        Qsegdir => {
            if ((omode & 3) != c.OREAD)
                return port.kerror(&port.Eperm);
            try info(SEG(ch.qid), &x);
        },
        else => {
            try info(SEG(ch.qid), &x);
            try dev.devpermcheck(@ptrCast(&x.owner), x.mode, omode);
            // As 9front: data has nothing behind it until va is written.
            if (TYPE(ch.qid) == Qdata and x.allocated == 0)
                return port.kerror("segment not yet allocated");
        },
    }
    ch.mode = @intCast(try sysfile.openmode(@bitCast(omode)));
    ch.flag |= c.COPEN;
    ch.offset = 0;
    return ch;
}

/// mkdir in the top directory makes a segment, owned by the caller.
fn segcreate(ch: *Chan, name: [*:0]const u8, omode: c_int, perm: c_uint) Error!*Chan {
    var err: [port.ERRMAX:0]u8 = undefined;
    try upmach();
    if (TYPE(ch.qid) != Qtopdir or (perm & c.DMDIR) == 0)
        return port.kerror(&port.Eperm);
    if ((omode & 3) != c.OREAD)
        return port.kerror(&port.Eperm);
    const id = h9_seg_create(name, @ptrCast(&up().user), perm & 0o777, &err);
    if (id < 0)
        return port.kerror(&err);
    dev.mkqid(&ch.qid, QID(@intCast(id), Qsegdir), 0, c.QTDIR);
    ch.mode = @intCast(try sysfile.openmode(@bitCast(omode)));
    ch.flag |= c.COPEN;
    ch.offset = 0;
    return ch;
}

fn segremove(ch: *Chan) Error!void {
    var err: [port.ERRMAX:0]u8 = undefined;
    try upmach();
    if (TYPE(ch.qid) != Qsegdir)
        return port.kerror(&port.Eperm);
    var x: Info = .{};
    try info(SEG(ch.qid), &x);
    // The owner's to remove, as a directory in a file server is.
    if (!std.mem.eql(u8, std.mem.sliceTo(&x.owner, 0), std.mem.sliceTo(@as([*:0]const u8, @ptrCast(&up().user)), 0)) and
        !std.mem.eql(u8, std.mem.sliceTo(@as([*:0]const u8, @ptrCast(&up().user)), 0), std.mem.span(@as([*:0]const u8, c.eve))))
        return port.kerror(&port.Eperm);
    if (h9_seg_remove(SEG(ch.qid), &err) < 0)
        return port.kerror(&err);
}

/// wstat changes a segment's mode, for its owner, and nothing else.
fn segwstat(ch: *Chan, db: [*]u8, n: c_int) Error!c_int {
    var err: [port.ERRMAX:0]u8 = undefined;
    try upmach();
    if (TYPE(ch.qid) != Qsegdir)
        return port.kerror(&port.Eperm);
    var x: Info = .{};
    try info(SEG(ch.qid), &x);
    if (!std.mem.eql(u8, std.mem.sliceTo(&x.owner, 0), std.mem.sliceTo(@as([*:0]const u8, @ptrCast(&up().user)), 0)))
        return port.kerror(&port.Eperm);
    const strs: [*]u8 = @ptrCast(c.smalloc(@intCast(n)));
    defer c.free(strs);
    var d: Dir = undefined;
    if (c.convM2D(db, @intCast(n), &d, strs) != n)
        return port.kerror(&port.Ebadstat);
    // A field left alone is ~0, or an empty string.
    if (d.name[0] != 0 and !std.mem.eql(u8, std.mem.span(@as([*:0]const u8, d.name)), std.mem.sliceTo(&x.name, 0)))
        return port.kerror(&port.Eperm);
    if (d.uid[0] != 0 or d.gid[0] != 0 or d.length != ~@as(@TypeOf(d.length), 0))
        return port.kerror(&port.Eperm);
    if (d.mode != ~@as(@TypeOf(d.mode), 0)) {
        if ((d.mode & c.DMDIR) == 0)
            return port.kerror(&port.Eperm);
        if (h9_seg_setmode(SEG(ch.qid), @intCast(d.mode & 0o777), &err) < 0)
            return port.kerror(&err);
    }
    return n;
}

fn segclose(ch: *Chan) Error!void {
    _ = ch;
}

fn readstr(off: i64, buf: ?*anyopaque, n_: c_int, str: []const u8) c_int {
    if (off < 0 or off >= str.len)
        return 0;
    const o: usize = @intCast(off);
    const n = @min(@as(usize, @intCast(@max(n_, 0))), str.len - o);
    @memcpy(@as([*]u8, @ptrCast(buf.?))[0..n], str[o..][0..n]);
    return @intCast(n);
}

fn segread(ch: *Chan, va: ?*anyopaque, n: c_int, off: i64) Error!c_int {
    var err: [port.ERRMAX:0]u8 = undefined;
    try upmach();
    switch (TYPE(ch.qid)) {
        Qtopdir, Qsegdir => return dev.devdirread(ch, @ptrCast(va.?), n, null, 0, &seggen),
        Qctl => {
            var text: [64]u8 = undefined;
            const len = h9_seg_ctltext(SEG(ch.qid), &text, &err);
            if (len < 0)
                return port.kerror(&err);
            return readstr(off, va, n, text[0..@intCast(len)]);
        },
        else => {
            const r = h9_seg_io(SEG(ch.qid), @ptrCast(va.?), n, off, 0, &err);
            if (r < 0)
                return port.kerror(&err);
            return @intCast(r);
        },
    }
}

fn segwrite(ch: *Chan, va: ?*const anyopaque, n: c_int, off: i64) Error!c_int {
    var err: [port.ERRMAX:0]u8 = undefined;
    try upmach();
    switch (TYPE(ch.qid)) {
        Qctl => {
            if (h9_seg_ctl(SEG(ch.qid), @ptrCast(va.?), n, &err) < 0)
                return port.kerror(&err);
            return n;
        },
        Qdata => {
            const r = h9_seg_io(SEG(ch.qid), @ptrCast(@constCast(va.?)), n, off, 1, &err);
            if (r < 0)
                return port.kerror(&err);
            return @intCast(r);
        },
        else => {},
    }
    return port.kerror(&port.Eperm);
}

pub const Device = dev.Native('g', "segment", .{
    .attach = segattach,
    .walk = segwalk,
    .stat = segstat,
    .open = segopen,
    .create = segcreate,
    .close = segclose,
    .read = segread,
    .write = segwrite,
    .remove = segremove,
    .wstat = segwstat,
    .gens = &.{&seggen},
});

pub fn exportC() void {
    @export(&Device.dev, .{ .name = "segmentdevtab" });
}
