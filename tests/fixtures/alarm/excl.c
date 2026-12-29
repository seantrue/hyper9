/*
 * Exclusive-use files (DMEXCL) in each directory named: a file created
 * with the bit is open by one channel at a time, stat shows the bit, and
 * wstat sets and clears it.
 */
#include <u.h>
#include <libc.h>

void
try(char *dir)
{
	char path[256];
	int fd, fd2;
	Dir *d, nd;

	snprint(path, sizeof path, "%s/excl.lock", dir);
	remove(path);
	fd = create(path, OWRITE, DMEXCL|0666);
	if(fd < 0){
		print("%s: create: %r\n", dir);
		return;
	}
	fd2 = open(path, OREAD);
	print("%s: second open while held %s\n", dir, fd2 < 0 ? "fails" : "works");
	if(fd2 >= 0)
		close(fd2);
	d = dirstat(path);
	print("%s: stat excl %d\n", dir, d != nil && (d->mode & DMEXCL) != 0);
	free(d);
	close(fd);
	fd = open(path, OREAD);
	fd2 = open(path, OREAD);
	print("%s: after close, open %s, another %s\n", dir, fd < 0 ? "fails" : "works", fd2 < 0 ? "fails" : "works");
	close(fd);
	nulldir(&nd);
	nd.mode = 0666;
	if(dirwstat(path, &nd) < 0){
		/* the environment takes no wstat, on 9front either */
		print("%s: wstat: %r\n", dir);
		remove(path);
		return;
	}
	fd = open(path, OREAD);
	fd2 = open(path, OREAD);
	print("%s: bit cleared, two opens %s\n", dir, fd >= 0 && fd2 >= 0 ? "work" : "fail");
	close(fd);
	close(fd2);
	nulldir(&nd);
	nd.mode = DMEXCL|0666;
	dirwstat(path, &nd);
	fd = open(path, OREAD);
	fd2 = open(path, OREAD);
	print("%s: bit set, second open %s\n", dir, fd >= 0 && fd2 < 0 ? "fails" : "works");
	close(fd);
	remove(path);
}

void
main(int argc, char **argv)
{
	int i;

	for(i = 1; i < argc; i++)
		try(argv[i]);
	exits(nil);
}
