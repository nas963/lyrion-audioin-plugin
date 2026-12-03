use strict;
use warnings;
use Test::More;
use lib 't/lib';

use Plugins::AudioIn::Analyze;
use Plugins::AudioIn::Peaks;
use SynthRecord;

my $rec = SynthRecord::make(rate => 8000);
my $rate = $rec->{rate};
my $p = Plugins::AudioIn::Peaks->new(rate => $rate);
my $peaks = Plugins::AudioIn::Peaks::parse($p->add($rec->{pcm}) . $p->flush);
my @want = @{ $rec->{tracks} };

sub near { my ($got, $exp, $tol, $name) = @_; ok(abs($got - $exp) <= $tol, sprintf('%s (%.2f s, expected %.2f s)', $name, $got / $rate, $exp / $rate)) }

# 1. silence only
my $r = Plugins::AudioIn::Analyze::analyze(peaks => $peaks, rate => $rate, frames => $rec->{frames});
ok($r->{floor_db} < -50 && $r->{floor_db} > -70, "noise floor $r->{floor_db} dBFS");
ok($r->{thr_db} <= -45, "threshold $r->{thr_db} dBFS");
is(scalar @{ $r->{tracks} }, 4, '4 tracks (a quiet passage and clicks do not cut)') or diag explain $r->{tracks};
my $tol = 0.06 * $rate;
near($r->{tracks}[0]{start}, $want[0][0] - 0.5 * $rate, $tol, 'first track: 0.5 s before the sound');
for my $i (1 .. 3) {
	near($r->{tracks}[$i]{start}, $want[$i][0] - 0.5 * $rate, $tol, "track " . ($i + 1) . ": 0.5 s before the sound");
	is($r->{tracks}[$i]{from}, 'silence', "track " . ($i + 1) . ": boundary from a pause");
	is($r->{tracks}[ $i - 1 ]{end}, $r->{tracks}[$i]{start}, "tracks " . $i . "/" . ($i + 1) . " continue without a gap");
}
near($r->{tracks}[-1]{end}, $want[-1][1] + 1.5 * $rate, $tol, 'end: 1.5 s after the sound (lead-out groove cut off)');

# 2. middle of the pause
$r = Plugins::AudioIn::Analyze::analyze(peaks => $peaks, rate => $rate, opt => { place => 'middle' });
near($r->{tracks}[1]{start}, ($want[0][1] + $want[1][0]) / 2, 0.1 * $rate, 'boundary in the middle of the pause');

# 3. a manual marker 3 s after the start of a pause moves to the pause; a marker far from a pause stays
my $late = $want[1][0] + 3 * $rate;
my $far = $want[0][0] + 10 * $rate;    # middle of the first track: 10 s from the pauses
$r = Plugins::AudioIn::Analyze::analyze(peaks => $peaks, rate => $rate,
	markers => [ { frame => $late, kind => 'user' }, { frame => $far, kind => 'user' } ]);
is(scalar @{ $r->{tracks} }, 5, q(a marker in the middle of the first track adds a boundary));
is($r->{tracks}[2]{from}, q(user), 'a marker near a pause -> the pause boundary, source user');
near($r->{tracks}[2]{start}, $want[1][0] - 0.5 * $rate, $tol, q(marker moved to the pause));
is($r->{tracks}[1]{start}, $far, 'a marker without a pause nearby stays where it is');

# 4. expected durations: 3 tracks by metadata (the second and third as "one" track without a pause is not possible,
#    so we take durations that join tracks 3 and 4) -> chooses 2 boundaries out of 3 pauses
my @d = (($want[0][1] - $want[0][0]) / $rate + 2, ($want[1][1] - $want[1][0]) / $rate + 1.5,
	($want[3][1] - $want[2][0]) / $rate + 1.5);
$r = Plugins::AudioIn::Analyze::analyze(peaks => $peaks, rate => $rate, durations => \@d);
is(scalar @{ $r->{tracks} }, 3, 'durations: exactly 3 tracks');
near($r->{tracks}[2]{start}, $want[2][0] - 0.5 * $rate, $tol, 'durations: the pause between 3 and 4 left out');

# 5. durations without a pause for a boundary -> estimate
@d = (10, 10, (($want[0][1] - $want[0][0]) / $rate) - 18 + 2, map { ($_->[1] - $_->[0]) / $rate + 2 } @want[ 1 .. 3 ]);
$r = Plugins::AudioIn::Analyze::analyze(peaks => $peaks, rate => $rate, durations => \@d);
is(scalar @{ $r->{tracks} }, 6, 'durations: 6 tracks');
ok((grep { $_->{from} eq 'estimate' } @{ $r->{tracks} }), 'a boundary without a pause is an estimate');

# 5b. durations a few seconds off (vinyl vs. CD timings): the real pause still wins over the estimate
my @span = map { ($want[ $_ + 1 ][0] - $want[$_][0]) / $rate } 0 .. $#want - 1;
@d = ($span[0] + 5, $span[1] - 5, @span[ 2 .. $#span ], ($want[-1][1] - $want[-1][0]) / $rate + 2);
$r = Plugins::AudioIn::Analyze::analyze(peaks => $peaks, rate => $rate, durations => \@d);
is(scalar @{ $r->{tracks} }, scalar @want, 'durations off by 5 s: all tracks');
ok(!(grep { $_->{from} eq 'estimate' } @{ $r->{tracks} }), 'durations off by 5 s: every boundary on a pause');
near($r->{tracks}[2]{start}, $want[2][0] - 0.5 * $rate, $tol, 'durations off by 5 s: boundary 2/3 on its pause');

# 5c. partial recording: the release has more (and longer) tracks than the take holds
@d = ($span[0], $span[1], 500, 300, 400);
$r = Plugins::AudioIn::Analyze::analyze(peaks => $peaks, rate => $rate, durations => \@d);
is(scalar @{ $r->{tracks} }, 3, 'partial: only the tracks that start inside the recording');
ok(!(grep { $_->{end} <= $_->{start} } @{ $r->{tracks} }), 'partial: no empty or negative track');
near($r->{tracks}[1]{start}, $want[1][0] - 0.5 * $rate, $tol, 'partial: boundary 1/2 on its pause');
ok($r->{tracks}[2]{partial}, 'partial: the cut last track is marked');
ok(!$r->{tracks}[1]{partial}, 'partial: a whole track is not marked');

# 6. empty and silence
$r = Plugins::AudioIn::Analyze::analyze(peaks => [], rate => $rate, frames => 1000);
is_deeply($r->{tracks}, [ { start => 0, end => 1000, from => 'edge' } ], 'empty: the whole take');
$r = Plugins::AudioIn::Analyze::analyze(peaks => [ map { [ 2, 2, 1 ] } 1 .. 500 ], rate => $rate);
is(scalar @{ $r->{tracks} }, 1, 'only noise: one whole');

done_testing;
