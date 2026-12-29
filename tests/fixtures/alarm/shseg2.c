/*
 * A shared segment costs its pages once in the process that attaches it:
 * 32 MB of one, written all over, fits under a limit that 64 MB wouldn't.
 * Children share it, and detaching and attaching again gives zeros.
 */
#include <u.h>
#include <libc.h>

enum { Len = 32*1024*1024, Step = 4096, Nkid = 4 };

void
main(void)
{
	uchar *p;
	ulong i, bad;
	int k;

	p = segattach(0, "shared", 0, Len);
	if(p == (void*)-1){
		print("segattach: %r\n");
		exits("segattach");
	}
	for(i = 0; i < Len; i += Step)
		p[i] = i / Step;
	for(k = 0; k < Nkid; k++)
		switch(fork()){
		case 0:
			bad = 0;
			for(i = 0; i < Len; i += Step)
				if(p[i] != (uchar)(i / Step))
					bad++;
			p[k + 1] = 0xa0 + k;
			exits(bad ? "bad" : nil);
		}
	bad = 0;
	for(k = 0; k < Nkid; k++){
		Waitmsg *w = wait();
		if(w == nil || w->msg[0] != 0)
			bad++;
		free(w);
	}
	print("children wrong %lud\n", bad);
	bad = 0;
	for(k = 0; k < Nkid; k++)
		if(p[k + 1] != 0xa0 + k)
			bad++;
	print("writes missing %lud\n", bad);
	if(segdetach(p) < 0)
		print("segdetach: %r\n");
	p = segattach(0, "shared", 0, Len);
	if(p == (void*)-1){
		print("second segattach: %r\n");
		exits("segattach");
	}
	bad = 0;
	for(i = 0; i < Len; i += Step)
		if(p[i] != 0)
			bad++;
	print("not zero %lud\n", bad);
	exits(nil);
}
