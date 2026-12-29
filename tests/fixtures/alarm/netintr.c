/*
 * A note ends a write to a TCP connection whose peer isn't reading, a read
 * of one with nothing to read, and a listen with nobody calling: each is
 * waiting in the kernel, not in the host's call.
 */
#include <u.h>
#include <libc.h>

int got;

int
handler(void*, char *msg)
{
	if(strcmp(msg, "alarm") == 0){
		got++;
		return 1;
	}
	return 0;
}

void
main(void)
{
	char adir[40], ldir[40], *buf;
	int acfd, lcfd, dfd, cfd;
	long n, total;

	atnotify(handler, 1);
	acfd = announce("tcp!127.0.0.1!17021", adir);
	if(acfd < 0)
		sysfatal("announce: %r");
	cfd = dial("tcp!127.0.0.1!17021", nil, nil, nil);
	if(cfd < 0)
		sysfatal("dial: %r");
	lcfd = listen(adir, ldir);
	if(lcfd < 0)
		sysfatal("listen: %r");
	dfd = accept(lcfd, ldir);
	if(dfd < 0)
		sysfatal("accept: %r");
	buf = mallocz(1<<20, 1);
	alarm(500);
	total = 0;
	for(;;){
		n = write(cfd, buf, 1<<20);
		if(n != 1<<20)
			break;
		total += n;
		if(total > 1024*(1<<20))
			break;
	}
	print("write stopped %d notes %d\n", n < (1<<20), got);
	alarm(300);
	n = read(cfd, buf, 10);
	print("read stopped %d notes %d\n", n < 0, got);
	alarm(300);
	n = listen(adir, ldir);
	print("listen stopped %d notes %d\n", n < 0, got);
	exits(nil);
}
