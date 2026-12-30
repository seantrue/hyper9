/*
 * Code a program writes into its own memory runs once segflush is called
 * on it (design/exec-segments.md): in data, in a segattach segment, after
 * a rewrite, in a child and in an RFMEM sibling; and not on the stack,
 * in an SG_NOEXEC segment, in memory nothing flushed, or without the
 * machine's mem.codegen. argv[1] is $objtype.
 */
#include <u.h>
#include <libc.h>

enum { SG_NOEXEC = 02000, Far = 400*1024 };

static ulong code[64];
static uchar far[512*1024];
static int arm;
static volatile int ready;

/* The compilers keep a global in a register through an empty loop. */
static int
isready(void)
{
	return ready;
}

/* A function that returns v. */
static void
emit(void *at, int v)
{
	ulong *w;
	uchar *b;

	if(arm){
		w = at;
		w[0] = 0x52800000 | v<<5;	/* mov w0, #v */
		w[1] = 0xd65f03c0;		/* ret */
	}else{
		b = at;
		b[0] = 0xb8;			/* mov eax, v */
		b[1] = v; b[2] = 0; b[3] = 0; b[4] = 0;
		b[5] = 0xc3;			/* ret */
	}
}

static int
call(void *at)
{
	return ((int(*)(void))at)();
}

/* Runs the code in a child: its value, or -1 if a note killed it. */
static int
try(void *at)
{
	Waitmsg *w;
	int r;
	char buf[8];

	switch(fork()){
	case -1:
		sysfatal("fork: %r");
	case 0:
		snprint(buf, sizeof buf, "%d", call(at));
		exits(buf);
	}
	w = wait();
	if(w == nil)
		return -2;
	r = strstr(w->msg, "fault") != nil || strstr(w->msg, "trap") != nil ? -1 : atoi(strrchr(w->msg, ' ') ? strrchr(w->msg, ' ')+1 : w->msg);
	free(w);
	return r;
}

void
main(int argc, char **argv)
{
	ulong stk[8];
	void *m, *n;
	int i;
	char addr[32];

	/* "run addr": what a new image finds at an address flushed before exec. */
	if(argc > 2 && strcmp(argv[1], "run") == 0){
		print("%d\n", call((void*)strtoull(argv[2], nil, 0)));
		exits(nil);
	}
	arm = argc > 1 && strcmp(argv[1], "arm64") == 0;

	emit(code, 42);
	print("data unflushed %d\n", try(code));
	if(segflush(code, sizeof code) < 0)
		print("segflush data: %r\n");
	print("data %d\n", try(code));

	/* exec starts a new image, whose data isn't executable. */
	switch(fork()){
	case -1:
		sysfatal("fork: %r");
	case 0:
		snprint(addr, sizeof addr, "%#llux", (uvlong)(uintptr)code);
		execl(argv[0], argv[0], "run", addr, nil);
		sysfatal("exec: %r");
	}
	{
		Waitmsg *w = wait();
		print("after exec %s\n", w != nil && w->msg[0] != 0 ? "faulted" : "ran");
		free(w);
	}

	emit(far+Far, 42);
	print("other chunk %d\n", try(far+Far));

	emit(stk, 42);
	print("segflush stack %d\n", segflush(stk, sizeof stk));
	print("stack %d\n", try(stk));

	m = segattach(0, "memory", 0, 64*1024);
	n = segattach(SG_NOEXEC, "memory", 0, 64*1024);
	if(m == (void*)-1 || n == (void*)-1)
		sysfatal("segattach: %r");
	emit(m, 42);
	emit(n, 42);
	print("segflush %d %d\n", segflush(m, 16), segflush(n, 16));
	print("segment %d\n", try(m));
	print("noexec %d\n", try(n));

	emit(m, 43);
	segflush(m, 16);
	print("rewritten %d\n", call(m));

	/* Small flushes all over one chunk, as a JIT makes them. */
	for(i = 0; i < 16; i++){
		emit((uchar*)m + i*4096 + 64, i);
		segflush((uchar*)m + i*4096 + 64, 16);
	}
	print("flushes %d %d\n", call((uchar*)m + 64), call((uchar*)m + 15*4096 + 64));

	/* A sibling already running guest code runs what this flushes. */
	switch(rfork(RFPROC|RFMEM)){
	case -1:
		sysfatal("rfork: %r");
	case 0:
		while(!isready())
			;
		exits(call(far) == 7 ? nil : "wrong");
	}
	sleep(100);
	emit(far, 7);
	segflush(far, 16);
	ready = 1;
	{
		Waitmsg *w = wait();
		print("sibling %s\n", w != nil && w->msg[0] == 0 ? "ran" : "failed");
		free(w);
	}
	exits(nil);
}
