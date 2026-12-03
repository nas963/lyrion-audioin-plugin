use strict;
use warnings;
use Test::More;
use Time::HiRes qw(time);

# Software RIAA (experimental): the curve against the published RIAA playback table, a sine through process(),
# the IEC rumble filter, clipping, and the cost of one second of 96 kHz stereo.

use Plugins::AudioIn::Riaa;
use Plugins::AudioIn::Pcm;

my %TABLE = (20 => 19.27, 50 => 16.95, 100 => 13.09, 500 => 2.65, 1000 => 0, 2000 => -2.61, 5000 => -8.21,
	10000 => -13.73);
my $db = sub { 20 * log($_[0]) / log(10) };

for my $rate (44100, 48000, 96000) {
	my $f = Plugins::AudioIn::Riaa->new(rate => $rate, mode => 'riaa');
	for my $hz (sort { $a <=> $b } keys %TABLE) {
		my $got = $db->($f->response($hz));
		ok(abs($got - $TABLE{$hz}) < 0.3, sprintf('%d Hz: %+.2f dB at %d (table %+.2f)', $hz, $got, $rate, $TABLE{$hz}));
	}
}

my $iec = Plugins::AudioIn::Riaa->new(rate => 96000, mode => 'riaa_iec');
my $d20 = $db->($iec->response(20)) - 19.27;
ok($d20 < -2.5 && $d20 > -3.5, sprintf('IEC: about -3 dB more at 20 Hz (%+.2f)', $d20));
ok(abs($db->($iec->response(1000))) < 0.05, 'IEC: 0 dB at 1 kHz');
ok($db->($iec->response(5)) < 19.27 - 10, 'IEC: rumble at 5 Hz well down');

# a 100 Hz sine at -30 dBFS through process(): +13.1 dB
my $rate = 96000;
my $amp = 0x7FFFFF * 10 ** (-30 / 20);
my $pcm = join '', map { my $v = int($amp * sin(2 * 3.14159265358979 * 100 * $_ / $rate)); Plugins::AudioIn::Pcm::pack_s24($v, -$v) } 0 .. $rate - 1;
my $f = Plugins::AudioIn::Riaa->new(rate => $rate, mode => 'riaa');
my $t0 = time;
my ($out, $clip) = $f->process($pcm);
my $secs = time - $t0;
is(length $out, length $pcm, 'same length out');
is($clip, 0, 'no clipping');
my @v = map { unpack('l<', "\0$_") / 256 } unpack('(a3)*', substr($out, length($out) / 2));    # second half: settled
my ($pl, $pr) = (0, 0);
for (my $i = 0; $i < @v; $i += 2) { $pl = abs $v[$i] if abs $v[$i] > $pl; $pr = abs $v[$i + 1] if abs $v[$i + 1] > $pr }
ok(abs($db->($pl / $amp) - 13.09) < 0.3, sprintf('100 Hz sine: %+.2f dB on the left', $db->($pl / $amp)));
ok(abs($db->($pr / $amp) - 13.09) < 0.3, 'and on the right');
diag(sprintf('process: %.2f s CPU-time for 1 s of 96 kHz stereo', $secs));

# loud bass clips and is counted
my $loud = join '', map { my $v = int(0x600000 * sin(2 * 3.14159265358979 * 30 * $_ / $rate)); Plugins::AudioIn::Pcm::pack_s24($v, $v) } 0 .. 9599;
my (undef, $c2) = Plugins::AudioIn::Riaa->new(rate => $rate)->process($loud);
ok($c2 > 0, "loud 30 Hz clips ($c2 samples)");

ok(!eval { Plugins::AudioIn::Riaa->new(rate => 96000, mode => 'x') }, 'unknown mode refused');

done_testing;
