use strict;
use warnings;
use Test::More;

# The audioin-capture helper process with a file source (no card): a reader via audioin-tap,
# recording with pre-recording, a marker and a pause, .flac/.peaks/.json at the end.

use File::Temp ();
use IPC::Open2 ();
use IO::Select ();
use JSON::PP ();
use POSIX ();
use Time::HiRes qw(time sleep);

use Plugins::AudioIn::Pcm;
use Plugins::AudioIn::Tools;

plan skip_all => 'no flac/metaflac' unless Plugins::AudioIn::Tools::find('flac') && Plugins::AudioIn::Tools::find('metaflac');

my $dir = File::Temp::tempdir(CLEANUP => 1);
$ENV{AUDIOIN_RUN_DIR} = "$dir/run";
mkdir "$dir/run";

# 3 s, 48 kHz, 24 bit stereo: ton 1 kHz na -6 dBFS
my $rate = 48000;
my $wav = "$dir/in.wav";
{
	my $pcm = '';
	for my $i (0 .. $rate * 3 - 1) {
		my $v = int(0x400000 * sin(2 * 3.14159265 * 1000 * $i / $rate));
		$pcm .= Plugins::AudioIn::Pcm::pack_s24($v, -$v);
	}
	open(my $fh, '>:raw', $wav) or die;
	print $fh 'RIFF', pack('V', 36 + length $pcm), 'WAVE', 'fmt ', pack('V v v V V v v', 16, 1, 2, $rate, $rate * 6, 6, 24),
		'data', pack('V', length $pcm), $pcm;
	close $fh;
}

my $JSON = JSON::PP->new;
my $pid = IPC::Open2::open2(my $out, my $in, $^X, (map { "-I$_" } @INC), '-MPlugins::AudioIn::Capture',
	'-e', 'Plugins::AudioIn::Capture::main()', '--', '--run-dir', "$dir/run", '--ring-sec', 20);
my $sel = IO::Select->new($out);
my @events;
my $buf = '';

sub send_cmd { print $in $JSON->encode($_[0]), "\n"; $in->flush }

# Waits for an event that satisfies $test, at most $secs.
sub wait_ev {
	my ($test, $secs) = @_;
	my $deadline = time + ($secs || 5);
	while (time < $deadline) {
		for my $i (0 .. $#events) {
			return splice(@events, $i, 1) if $test->($events[$i]);
		}
		next unless $sel->can_read(0.1);
		my $n = sysread($out, my $chunk, 65536);
		last unless $n;
		$buf .= $chunk;
		while ($buf =~ s/\A([^\n]*)\n//) {
			my $e = eval { $JSON->decode($1) } or next;
			push @events, $e;
		}
	}
	return undef;
}

ok(wait_ev(sub { $_[0]{ev} eq 'ready' }), 'helper ready');
ok(-S "$dir/run/tap.sock", 'the socket for readers exists');

send_cmd({ cmd => 'open', src => 'file', path => "$dir/missing.wav" });
my $e = wait_ev(sub { $_[0]{ev} eq 'closed' });
is($e && $e->{err}, 'no_file', 'missing file: error');

send_cmd({ cmd => 'open', src => 'file', path => $wav, loop => 1 });
$e = wait_ev(sub { $_[0]{ev} eq 'opened' });
ok($e, 'file source opened');
is($e && $e->{rate}, $rate, 'rate from the file');

# meter
send_cmd({ cmd => 'meter', on => 1 });
# the first window right after open can hold only a few frames; judge a full one (>= 0.1 s)
$e = wait_ev(sub { $_[0]{ev} eq 'meter' && $_[0]{pos} >= $rate / 2 }, 3);
ok($e, 'meter event');
ok($e && abs($e->{pk}[0] - -6) < 0.5, 'meter: peak around -6 dBFS') or diag explain $e;

# a reader via audioin-tap: after 1 s it has ~1 s + delay of sound
sleep 1;
my $tap = "$INC[0]/Plugins/AudioIn/Bin/audioin-tap";
($tap) = grep { -f } map { "$_/Plugins/AudioIn/Bin/audioin-tap" } @INC unless -f $tap;
open(my $tfh, '-|', $^X, $tap, 'audioin://live?delay=0.5') or die "tap: $!";
binmode $tfh;
my $t0 = time;
my $got = '';
my $tsel = IO::Select->new($tfh);
while (time - $t0 < 1.5) {
	next unless $tsel->can_read(0.1);
	my $n = sysread($tfh, my $chunk, 65536);
	last unless $n;
	$got .= $chunk;
}
my $secs = length($got) / 6 / $rate;
ok($secs > 1.6 && $secs < 2.4, sprintf('reader: %.2f s of sound for 1.5 s (0.5 s ahead + real time)', $secs));
is(length($got) % 6, 0, 'reader: whole frames');
my @v = Plugins::AudioIn::Pcm::top16(substr($got, 0, 600));
ok((grep { abs($_) > 10000 } @v), 'reader: the data holds a tone');
$e = wait_ev(sub { $_[0]{ev} eq 'client' && $_[0]{n} == 1 });
ok($e, 'the helper reports the reader');
close $tfh;

# recording: pre-recording 0.5 s, marker, pause 0.5 s, resume, stop
send_cmd({ cmd => 'rec_start', id => 't1', path => "$dir/take.flac", preroll => 0.5, level => 0 });
$e = wait_ev(sub { $_[0]{ev} eq 'rec' });
is($e && $e->{state}, 'rec', 'recording started');
ok($e && abs($e->{preroll} - 0.5) < 0.01, 'pre-recording 0.5 s');
sleep 0.5;
send_cmd({ cmd => 'marker' });
$e = wait_ev(sub { $_[0]{ev} eq 'marker' });
ok($e && $e->{frame} > $rate * 0.9 && $e->{frame} < $rate * 1.2, 'marker around 1 s in the file') or diag explain $e;
send_cmd({ cmd => 'rec_pause' });
ok(wait_ev(sub { $_[0]{ev} eq 'rec' && $_[0]{state} eq 'paused' }), 'pause');
sleep 0.5;
send_cmd({ cmd => 'rec_resume' });
ok(wait_ev(sub { $_[0]{ev} eq 'marker' && $_[0]{kind} eq 'pause' }), 'resume creates a pause marker');
sleep 0.5;
send_cmd({ cmd => 'rec_stop' });
$e = wait_ev(sub { $_[0]{ev} eq 'rec' && $_[0]{state} eq 'stopped' }, 15);
ok($e && $e->{ok}, 'take finished') or diag explain $e;
ok(-f "$dir/take.flac", '.flac exists');
ok(!-e "$dir/take.flac.part", 'no .part');

my $meta = Plugins::AudioIn::Tools::find('metaflac');
my ($total, $srate, $bps) = split /\s+/, `$meta --show-total-samples --show-sample-rate --show-bps $dir/take.flac`;
is($total, $e->{frames}, 'number of samples in the file = reported');
is($srate, $rate, 'file rate');
is($bps, 24, '24 bit');
my $len = $total / $rate;
ok($len > 1.4 && $len < 1.9, sprintf(q(duration %.2f s: 0.5 pre-recording + ~0.5 until the pause + ~0.5 after resume), $len));

my $peaks = -s "$dir/take.peaks";
is($peaks, 6 * POSIX::ceil($total / ($rate / 100)), '.peaks: one record per 10 ms');
open(my $jf, '<', "$dir/take.json") or die;
my $j = $JSON->decode(do { local $/; <$jf> });
is($j->{frames}, $total, '.json: frames');
is(scalar @{ $j->{segments} }, 2, '.json: two segments (pause)');
is_deeply([ map { $_->{kind} } @{ $j->{markers} } ], [ 'user', 'pause' ], '.json: markers');
ok($j->{done} && $j->{ok}, '.json: finished');

# a second take while the first no longer exists; closing the source in the middle of a take closes the take
send_cmd({ cmd => 'rec_start', id => 't2', path => "$dir/take2.flac", preroll => 0, level => 0 });
ok(wait_ev(sub { $_[0]{ev} eq 'rec' && $_[0]{state} eq 'rec' }), 'second take');
sleep 0.3;
send_cmd({ cmd => 'close' });
$e = wait_ev(sub { $_[0]{ev} eq 'rec' && $_[0]{state} eq 'stopped' }, 15);
ok($e && $e->{ok}, 'closing the input finishes the take');

# EOF on stdin stops the helper
close $in;
my $t = time;
while (time - $t < 5) { last if waitpid($pid, POSIX::WNOHANG()) == $pid; sleep 0.1 }
ok(!kill(0, $pid), 'the helper exits on EOF');
ok(!-e "$dir/run/tap.sock", 'socket deleted');

done_testing;
