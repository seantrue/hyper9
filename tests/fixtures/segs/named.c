/*
 * Named segments (design/named-segments.md): attaches a segment of the
 * segment device's by name and does one thing with it.
 *
 *	named put seg off c	writes the character at the offset
 *	named get seg off	prints the character there
 *	named wait seg off	waits for a character there, and prints it
 *	named ro seg off	attaches read-only and prints the character
 *	named where seg		prints where segattach puts it, given another
 *				address and length, and what a second attach
 *				and a segbrk say
 *	named hold seg		attaches, removes it from #g, and shows it's
 *				still there and can't be attached again
 *	named exec seg [cexec]	attaches, writes, and execs "named peek"
 *	named peek addr		prints the character at an address
 *	named fill seg		writes every page and counts what it reads back
 *	named code seg objtype	writes a function through data, attaches
 *				read-only, flushes, calls it, then writes
 *	named status seg	prints its kind in /proc/n/segment
 */
#include <u.h>
#include <libc.h>

enum { SG_NOEXEC = 02000 };

static uchar*
att(int attr, char *seg)
{
	uchar *p;

	p = segattach(attr, seg, 0, 0);
	if(p == (void*)-1){
		print("segattach: %r\n");
		exits("segattach");
	}
	return p;
}

static ulong
seglen(char *seg)
{
	char buf[128], *f[4];
	int fd, n;

	snprint(buf, sizeof buf, "#g/%s/ctl", seg);
	fd = open(buf, OREAD);
	if(fd < 0 || (n = read(fd, buf, sizeof buf - 1)) <= 0)
		sysfatal("ctl: %r");
	close(fd);
	buf[n] = 0;
	if(tokenize(buf, f, nelem(f)) != 3)
		sysfatal("ctl: bad text");
	return strtoul(f[2], nil, 0);
}

void
main(int argc, char **argv)
{
	uchar *p, *q;
	char *what, *seg, buf[256], *l, *e;
	ulong off, len, i, bad;
	int fd, n, arm;
	Waitmsg *w;

	if(argc < 3)
		sysfatal("usage");
	what = argv[1];
	seg = argv[2];
	off = argc > 3 ? strtoul(argv[3], nil, 0) : 0;

	if(strcmp(what, "peek") == 0){
		p = (uchar*)strtoull(seg, nil, 0);
		print("peek %c\n", p[0]);
		exits(nil);
	}
	if(strcmp(what, "put") == 0){
		p = att(0, seg);
		p[off] = argv[4][0];
	}else if(strcmp(what, "get") == 0){
		p = att(0, seg);
		print("get %c\n", p[off]);
	}else if(strcmp(what, "wait") == 0){
		p = att(0, seg);
		for(i = 0; i < 2000 && p[off] == 0; i++)
			sleep(5);
		print("wait %c\n", p[off] ? p[off] : '?');
	}else if(strcmp(what, "ro") == 0){
		p = att(SG_RONLY, seg);
		print("ro %c\n", p[off]);
	}else if(strcmp(what, "where") == 0){
		p = segattach(0, seg, (void*)0x30001000, 1);
		print("at %#llux\n", (uvlong)(uintptr)p);
		q = segattach(0, seg, 0, 0);
		if(q == (void*)-1)
			print("again: %r\n");
		if(segbrk(p, p + 4096) == (void*)-1)
			print("segbrk: %r\n");
		print("detach %d\n", segdetach(p));
		q = segattach(0, seg, 0, 0);
		print("after %s\n", q == p ? "same" : "moved");
	}else if(strcmp(what, "hold") == 0){
		p = att(0, seg);
		p[0] = 'H';
		snprint(buf, sizeof buf, "#g/%s", seg);
		print("remove %d\n", remove(buf));
		print("held %c\n", p[0]);
		if(segattach(0, seg, 0, 0) == (void*)-1)
			print("again: %r\n");
		if(access(buf, AEXIST) < 0)
			print("unlisted\n");
	}else if(strcmp(what, "exec") == 0){
		p = att(argc > 3 ? SG_CEXEC : 0, seg);
		p[0] = 'X';
		snprint(buf, sizeof buf, "%#llux", (uvlong)(uintptr)p);
		execl(argv[0], argv[0], "peek", buf, nil);
		sysfatal("exec: %r");
	}else if(strcmp(what, "fill") == 0){
		len = seglen(seg);
		p = att(0, seg);
		for(i = 0; i < len; i += 4096)
			p[i] |= 1;
		bad = 0;
		for(i = 0; i < len; i += 4096)
			if(p[i] != 1)
				bad++;
		print("fill %lud bad %lud\n", len / 4096, bad);
	}else if(strcmp(what, "code") == 0){
		arm = argc > 3 && strcmp(argv[3], "arm64") == 0;
		snprint(buf, sizeof buf, "#g/%s/data", seg);
		fd = open(buf, OWRITE);
		if(fd < 0)
			sysfatal("data: %r");
		if(arm)
			n = pwrite(fd, "\x40\x05\x80\x52\xc0\x03\x5f\xd6", 8, 0);	/* mov w0, #42; ret */
		else
			n = pwrite(fd, "\xb8\x2a\x00\x00\x00\xc3", 6, 0);	/* mov eax, 42; ret */
		close(fd);
		if(n < 6)
			sysfatal("write code: %r");
		p = att(SG_RONLY, seg);
		print("segflush %d\n", segflush(p, 16));
		print("code %d\n", ((int(*)(void))p)());
		switch(fork()){
		case 0:
			p[0] = 0;
			exits(nil);
		}
		w = wait();
		print("write %s\n", w != nil && w->msg[0] != 0 ? "faulted" : "went through");
	}else if(strcmp(what, "status") == 0){
		att(0, seg);
		snprint(buf, sizeof buf, "/proc/%d/segment", getpid());
		fd = open(buf, OREAD);
		n = fd < 0 ? -1 : read(fd, buf, sizeof buf - 1);
		if(n < 0)
			sysfatal("segment: %r");
		buf[n] = 0;
		for(l = buf; l != nil && *l; l = e ? e + 1 : nil){
			e = strchr(l, '\n');
			if(e)
				*e = 0;
			if(strncmp(l, "Shared", 6) == 0)
				print("%.6s\n", l);
		}
	}else
		sysfatal("%s?", what);
	exits(nil);
}
