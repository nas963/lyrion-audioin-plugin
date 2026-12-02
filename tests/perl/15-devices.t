use strict;
use warnings;
use Test::More;

use File::Copy ();
use File::Temp ();
use Plugins::AudioIn::Devices;

my $fx = 't/fixtures/asound';

# Audio$OS with the Omega: SMSL (output only) + Omega (2 stereo inputs)
my $root = File::Temp::tempdir(CLEANUP => 1);
File::Copy::copy("$fx/omega-cards.txt", "$root/cards");
File::Copy::copy("$fx/omega-pcm.txt", "$root/pcm");
mkdir "$root/card0";
mkdir "$root/card1";
File::Copy::copy("$fx/smsl-stream0.txt", "$root/card0/stream0");
File::Copy::copy("$fx/omega-stream0.txt", "$root/card1/stream0");
File::Copy::copy("$fx/omega-stream1.txt", "$root/card1/stream1");

my $l = Plugins::AudioIn::Devices::list(root => $root);
is(scalar @$l, 2, 'two inputs (SMSL has no capture)');
is($l->[0]{dev}, 'hw:CARD=Omega,DEV=0', 'name by card, not by index');
is($l->[1]{dev}, 'hw:CARD=Omega,DEV=1', 'second input');
is($l->[0]{card_name}, 'Lexicon Omega', 'card name');
ok($l->[0]{usb}, 'USB');
is_deeply($l->[0]{formats}, [qw(S24_3LE S16_LE)], 'recording formats, 24 bit first');
is_deeply($l->[0]{rates}, [ 44100, 48000 ], 'rates');
is_deeply($l->[0]{channels}, [2], 'channels');
is(Plugins::AudioIn::Devices::best_format($l->[0]{formats}), 'S24_3LE', 'best format');
is(Plugins::AudioIn::Devices::best_rate($l->[0]{rates}, 96000), 48000, '96 kHz not supported -> 48 kHz');
is(Plugins::AudioIn::Devices::best_rate([ 44100, 48000, 96000 ], 96000), 96000, '96 kHz supported');
is(Plugins::AudioIn::Devices::best_rate([ 88200, 96000 ], 48000), 88200, 'only higher -> the smallest');

# SMSL stream: playback only, the capture part is empty
my $s = Plugins::AudioIn::Devices::parse_stream(do { local (@ARGV, $/) = "$fx/smsl-stream0.txt"; <> });
is_deeply($s->{formats}, [], 'SMSL: no capture formats');

# Development server: HDA card (not USB, no stream file -> capabilities unknown)
my $dev = do { local (@ARGV, $/) = "$fx/devsrv.txt"; <> };
my ($cards, $pcm) = split /^===\n/m, $dev;
my $r2 = File::Temp::tempdir(CLEANUP => 1);
open(my $fh, '>', "$r2/cards") or die; print $fh $cards; close $fh;
open($fh, '>', "$r2/pcm") or die; print $fh $pcm; close $fh;
$l = Plugins::AudioIn::Devices::list(root => $r2);
is_deeply([ map { $_->{dev} } @$l ], [ 'hw:CARD=PCH,DEV=0', 'hw:CARD=PCH,DEV=2' ], 'HDA: two analog inputs, HDMI skipped');
ok(!$l->[0]{usb}, 'HDA is not USB');
is_deeply($l->[0]{rates}, [], 'HDA: rates unknown');

# rate range in the stream file
$s = Plugins::AudioIn::Devices::parse_stream("Capture:\n  Interface 1\n    Format: S32_LE\n    Channels: 4\n    Rates: 44100 - 192000 (continuous)\n");
is_deeply($s->{rates}, [ 44100, 48000, 88200, 96000, 176400, 192000 ], 'range -> the usual ones');
is_deeply($s->{channels}, [4], '4 channels');

is_deeply(Plugins::AudioIn::Devices::list(root => '/missing'), [], 'no /proc/asound');

# arecord --dump-hw-params (HDA)
my $hw = do { local (@ARGV, $/) = "$fx/hda-hw-params.txt"; <> };
my $caps = Plugins::AudioIn::Devices::parse_hw_params($hw);
is_deeply($caps->{formats}, [qw(S32_LE S16_LE)], q(HDA: formats, 32 bit before 16));
is_deeply($caps->{rates}, [ 44100, 48000, 88200, 96000, 176400, 192000 ], q(HDA: rate range));
is_deeply($caps->{channels}, [2], q(HDA: channels));
is(Plugins::AudioIn::Devices::best_format($caps->{formats}), q(S32_LE), q(HDA: best format S32_LE));
my @argv;
$caps = Plugins::AudioIn::Devices::probe(q(hw:CARD=PCH,DEV=0), arecord => q(/x/arecord), run => sub { @argv = @_; $hw });
is_deeply($caps->{rates}[0], 44100, q(probe: parses the output));
is($argv[2], q(hw:CARD=PCH,DEV=0), q(probe: device in argv));
ok(!Plugins::AudioIn::Devices::probe(q(x), arecord => q(/x), run => sub { q(arecord: audio open error: Device or resource busy) }), q(probe: busy -> undef));
done_testing;
