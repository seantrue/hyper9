/*
 * 40 children inherit a 32 MB shared segment, and each sees the others'
 * writes: its pages are the segment's, not a copy for each child.
 */
#include <u.h>
#include <libc.h>

void
main(void)
{
	int i, n, pid;
	char *p;

	p = segattach(0, "shared", 0, 32*1024*1024);
	if(p == (void*)-1)
		sysfatal("segattach: %r");
	n = 0;
	for(i = 0; i < 40; i++){
		pid = rfork(RFPROC|RFFDG|RFNOWAIT);
		if(pid < 0){
			print("rfork %d: %r\n", i);
			break;
		}
		if(pid == 0){
			p[i*4096] = 2;
			sleep(2000);
			exits(nil);
		}
		n++;
	}
	sleep(500);
	print("children %d\n", n);
	for(i = 0; i < n; i++)
		if(p[i*4096] != 2)
			break;
	print("writes seen %d\n", i);
	postnote(PNGROUP, getpid(), "kill");
	exits(nil);
}
