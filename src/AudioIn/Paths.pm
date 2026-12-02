package Plugins::AudioIn::Paths;

# Paths shared by the LMS plugin, the helper process (audioin-capture) and audioin-tap. Pure Perl.
# The socket for readers is in the first folder from the list that can be created/written; tap looks in the same
# order, so which one was chosen does not have to be written anywhere.

use strict;
use warnings;

use constant SOCK_NAME => 'tap.sock';

# AUDIOIN_RUN_DIR (tests) replaces the whole list.
sub run_dirs {
	return ($ENV{AUDIOIN_RUN_DIR}) if $ENV{AUDIOIN_RUN_DIR};
	my $uid = $<;
	return ('/run/audioin', '/dev/shm/audioin', ($ENV{TMPDIR} && $ENV{TMPDIR} =~ m{^/} ? "$ENV{TMPDIR}/audioin-$uid" : "/tmp/audioin-$uid"));
}

# The first folder that exists (or can be created) and can be written to.
sub pick_run_dir {
	my (@dirs) = @_ ? @_ : run_dirs();
	for my $d (@dirs) {
		mkdir $d, 0755 unless -d $d;
		return $d if -d $d && -w _;
	}
	return undef;
}

# Sockets that exist, in order (tap tries them in turn).
sub existing_sockets {
	my (@dirs) = @_ ? @_ : run_dirs();
	return grep { -S $_ } map { "$_/" . SOCK_NAME } @dirs;
}

1;
