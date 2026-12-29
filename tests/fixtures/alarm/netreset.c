/*
 * A write to a connection the peer has reset: the first fails with the
 * reset, the next with the closed connection, on every host.
 */
#include <u.h>
#include <libc.h>

void
main(void)
{
	char adir[40], ldir[40], err[ERRMAX];
	int acfd, lcfd, dfd, cfd, i;

	acfd = announce("tcp!127.0.0.1!17035", adir);
	if(acfd < 0)
		sysfatal("announce: %r");
	cfd = dial("tcp!127.0.0.1!17035", nil, nil, nil);
	if(cfd < 0)
		sysfatal("dial: %r");
	lcfd = listen(adir, ldir);
	if(lcfd < 0)
		sysfatal("listen: %r");
	dfd = accept(lcfd, ldir);
	if(dfd < 0)
		sysfatal("accept: %r");
	/* closing with no linger time resets the connection */
	if(fprint(lcfd, "sockopt linger 0") < 0)
		sysfatal("linger: %r");
	close(dfd);
	close(lcfd);
	sleep(300);
	for(i = 0; i < 2; i++){
		if(write(cfd, "x", 1) == 1){
			print("write %d went\n", i);
			continue;
		}
		rerrstr(err, sizeof err);
		if(strstr(err, "reset") != nil)
			print("write %d: reset\n", i);
		else if(strstr(err, "roken pipe") != nil || strstr(err, "shutdown") != nil)
			print("write %d: closed\n", i);
		else
			print("write %d: %s\n", i, err);
	}
	exits(nil);
}
