/*
 * alarm(2): the note comes when the time is up and interrupts a sleep, a
 * second alarm replaces the first and returns what was left of it, and
 * alarm(0) cancels.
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
	long r;

	atnotify(handler, 1);
	r = alarm(5000);
	print("first %ld\n", r);
	r = alarm(200);
	print("left %d\n", r > 4000 && r <= 5000);
	if(sleep(3000) < 0)
		print("sleep interrupted\n");
	print("got %d\n", got);
	alarm(100);
	r = alarm(0);
	print("cancelled %d\n", r > 0 && r <= 100);
	sleep(300);
	print("got %d\n", got);
	exits(nil);
}
