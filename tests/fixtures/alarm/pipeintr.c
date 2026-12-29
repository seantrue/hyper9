/*
 * A note that ends a write to a pipe which is waiting for its reader: the
 * write returns the count of what it had put on the pipe, and the reader gets
 * exactly that, so writing the rest gives the reader the whole once.
 */
#include <u.h>
#include <libc.h>

enum { Total = 1024*1024 };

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
	int p[2], i;
	long n, m, sum;
	char *buf, rb[8192];

	buf = malloc(Total);
	for(i = 0; i < Total; i++)
		buf[i] = i % 251;
	pipe(p);
	switch(fork()){
	case 0:
		close(p[1]);
		sleep(1000);
		sum = 0;
		for(n = 0; (m = read(p[0], rb, sizeof rb)) > 0; n += m)
			for(i = 0; i < m; i++)
				if((uchar)rb[i] != (n + i) % 251)
					sum++;
		print("read %ld wrong %ld\n", n, sum);
		exits(nil);
	}
	close(p[0]);
	atnotify(handler, 1);
	alarm(300);
	n = write(p[1], buf, Total);
	print("write stopped %d notes %d\n", n > 0 && n < Total, got);
	if(n > 0 && n < Total)
		if(write(p[1], buf + n, Total - n) != Total - n)
			print("rest failed: %r\n");
	close(p[1]);
	waitpid();
	exits(nil);
}
