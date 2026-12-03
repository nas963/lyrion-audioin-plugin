package Plugins::AudioIn::Analyze;

# Suggested track boundaries in a recording from the .peaks records (Peaks.pm: 10 ms windows). Pure Perl.
#
# analyze(peaks => [[maxL, maxR, rms], ...], rate => 96000, window_ms => 10,
#         markers => [ { frame, kind } ],          manual markers from the recording (user / pause)
#         durations => [ s1, s2, ... ],            expected track durations (metadata), optional
#         opt => { gap_s => 1.0, above_floor_db => 6, max_thr_db => -45, lead_s => 0.5, tail_s => 1.5,
#                  snap_s => 8, place => 'before'|'middle' })
# -> { floor_db, thr_db, music => [start, end] (frames), gaps => [[from, to], ...],
#      tracks => [ { start, end, from => 'silence'|'user'|'pause'|'estimate'|'edge', partial => 1 (optional) } ] }
#
# Rules:
# 1. Noise floor = 10th percentile of the RMS (skewed toward silence: lead-in groove, pauses between tracks).
#    Silence threshold = floor + above_floor_db, but at most max_thr_db.
# 2. The window RMS goes through a 50 ms median (clicks of a few ms do not break the silence).
# 3. Pause = continuously below the threshold >= gap_s, between the start and the end of the music.
# 4. Boundary in a pause: lead_s before the start of the next track ('before') or the middle of the pause ('middle').
# 5. The first track starts lead_s before the start of the music, the last ends tail_s after the end.
# 6. A manual marker moves to the boundary of the nearest pause within snap_s; otherwise it stays where it is.
#    Pauses without markers are boundaries too (the user deletes them in the editor).
# 7. With expected durations: from the candidates (pauses and markers) exactly N-1 boundaries are chosen that
#    best fit the durations (dynamic programming); if a candidate is missing, the boundary is
#    estimated from the durations ('estimate'). A pause or marker up to fit_tol_s from the expected place beats
#    an estimate.
# 8. If the durations add up to much more than the recording (a partial side), only the tracks whose expected
#    start is inside the recording are kept; the last one gets partial => 1 if it is shorter than half its duration.

use strict;
use warnings;

use constant FS => 32768;

our %DEFAULTS = (gap_s => 1.0, above_floor_db => 6, max_thr_db => -45, min_thr_db => -70, lead_s => 0.5,
	tail_s => 1.5, snap_s => 8, place => 'before', music_min_s => 0.3, fit_tol_s => 8, open_min_s => 5);

sub _db { my ($v) = @_; return $v > 0 ? 20 * log($v / FS) / log(10) : -120 }

sub analyze {
	my (%a) = @_;
	my $pk = $a{peaks} || [];
	my $rate = $a{rate} || 48000;
	my $wms = $a{window_ms} || 10;
	my %o = (%DEFAULTS, %{ $a{opt} || {} });
	my $wf = $rate * $wms / 1000;                 # frames per window
	my $total = $a{frames} // int(@$pk * $wf);
	my $n = @$pk;
	return { floor_db => undef, thr_db => undef, music => [ 0, $total ], gaps => [], tracks => [ { start => 0, end => $total, from => 'edge' } ] }
		unless $n;

	# RMS (dB) per window, then a median over 5 windows: a click of a few ms raises one window and
	# the median ignores it (an average would smear it over 50 ms above the threshold).
	my @db = map { _db($_->[2]) } @$pk;
	my $k = int(50 / $wms) || 1;
	my $h = int($k / 2);
	my @sm;
	for my $i (0 .. $n - 1) {
		my $a0 = $i - $h < 0 ? 0 : $i - $h;
		my $a1 = $i + $h > $n - 1 ? $n - 1 : $i + $h;
		my @w = sort { $a <=> $b } @db[ $a0 .. $a1 ];
		$sm[$i] = $w[ int(@w / 2) ];
	}

	my @sorted = sort { $a <=> $b } @sm;
	my $floor = $sorted[ int(@sorted * 0.10) ];
	my $thr = $floor + $o{above_floor_db};
	$thr = $o{max_thr_db} if $thr > $o{max_thr_db};
	$thr = $o{min_thr_db} if $thr < $o{min_thr_db};

	# start and end of the music: the first/last run above the threshold longer than music_min_s
	my $need = int($o{music_min_s} * 1000 / $wms) || 1;
	my ($m0, $m1);
	my $run = 0;
	for my $i (0 .. $n - 1) {
		$run = $sm[$i] > $thr ? $run + 1 : 0;
		if ($run >= $need) { $m0 = $i - $need + 1; last }
	}
	$run = 0;
	for (my $i = $n - 1; $i >= 0; $i--) {
		$run = $sm[$i] > $thr ? $run + 1 : 0;
		if ($run >= $need) { $m1 = $i + $need; last }
	}
	unless (defined $m0 && defined $m1 && $m1 > $m0) {
		return { floor_db => _r($floor), thr_db => _r($thr), music => [ 0, $total ], gaps => [],
			tracks => [ { start => 0, end => $total, from => 'edge' } ] };
	}

	# pauses between m0 and m1
	my $gapw = int($o{gap_s} * 1000 / $wms) || 1;
	my @gaps;
	my $g0;
	for my $i ($m0 .. $m1) {
		my $quiet = $i < $m1 && $sm[$i] <= $thr;
		if ($quiet) { $g0 //= $i; next }
		if (defined $g0) {
			push @gaps, [ $g0, $i ] if $i - $g0 >= $gapw;
			undef $g0;
		}
	}
	my $f = sub { my $x = int($_[0] * $wf + 0.5); $x < 0 ? 0 : $x > $total ? $total : $x };
	my $lead = int($o{lead_s} * $rate);
	my @gapf = map { [ $f->($_->[0]), $f->($_->[1]) ] } @gaps;
	my $boundary = sub {
		my ($g) = @_;
		return int(($g->[0] + $g->[1]) / 2) if $o{place} eq 'middle';
		my $b = $g->[1] - $lead;
		return $b < $g->[0] ? $g->[0] : $b;
	};
	my $start = $f->($m0) - $lead;
	$start = 0 if $start < 0;
	my $end = $f->($m1) + int($o{tail_s} * $rate);
	$end = $total if $end > $total;

	# candidates: pauses (with a boundary) and manual markers (moved to a pause within snap_s)
	my %cand;    # frame -> source
	$cand{ $boundary->($_) } = 'silence' for @gapf;
	my $snap = int($o{snap_s} * $rate);
	for my $m (@{ $a{markers} || [] }) {
		my $fr = $m->{frame} // next;
		next if $fr <= $start || $fr >= $end;
		my ($best, $bd);
		for my $g (@gapf) {
			my $b = $boundary->($g);
			my $d = $fr < $g->[0] ? $g->[0] - $fr : $fr > $g->[1] ? $fr - $g->[1] : 0;
			($best, $bd) = ($b, $d) if $d <= $snap && (!defined $bd || $d < $bd);
		}
		my $kind = ($m->{kind} // 'user') eq 'pause' ? 'pause' : 'user';
		if (defined $best) { $cand{$best} = $kind } else { $cand{$fr} = $kind }
	}
	my @cands = sort { $a <=> $b } grep { $_ > $start && $_ < $end } keys %cand;

	my @bounds;
	my ($open, @dur);
	if ($a{durations} && @{ $a{durations} } > 1) {
		@dur = @{ $a{durations} };
		# a partial recording (half a side, the rest in the next take): keep only the tracks whose expected start
		# is inside the recording; the last one is probably cut ("open" end)
		my $avail = ($end - $start) / $rate;
		my $exp = 0;
		$exp += $_ for @dur;
		if ($exp > $avail * 1.25) {
			my ($c, $k) = (0, 0);
			while ($k < @dur && $c < $avail - $o{open_min_s}) { $c += $dur[$k]; $k++ }
			splice @dur, ($k || 1);
			$open = 1;
		}
		@bounds = @dur > 1
			? _fit_durations([ map { $_ * $rate } @dur ], \@cands, \%cand, $start, $end, $rate,
				tol_s => $o{fit_tol_s}, open => $open)
			: ();
	}
	else {
		@bounds = map { [ $_, $cand{$_} ] } @cands;
	}

	# from = where the boundary at the START of the track comes from (first track: edge)
	my @starts = ([ $start, q(edge) ], @bounds);
	my @tracks;
	for my $i (0 .. $#starts) {
		push @tracks, { start => $starts[$i][0], end => $i < $#starts ? $starts[ $i + 1 ][0] : $end, from => $starts[$i][1] };
	}
	# the cut last track of a partial recording: shorter than half of the expected duration
	if ($open && @tracks == @dur) {
		my $t = $tracks[-1];
		$t->{partial} = 1 if $t->{end} - $t->{start} < 0.5 * $dur[-1] * $rate;
	}
	return { floor_db => _r($floor), thr_db => _r($thr), music => [ $f->($m0), $f->($m1) ],
		gaps => \@gapf, tracks => \@tracks };
}

sub _r { return defined $_[0] ? sprintf('%.1f', $_[0]) + 0 : undef }

# Chooses N-1 boundaries (N = number of durations) from the candidates so that the sum of squared deviations of track lengths from
# the expected ones is the smallest. A candidate can also be skipped; if there are fewer of them than boundaries, or
# the best solution is worse than the estimate, the boundary is the estimate (cumulative duration, 'estimate').
#
# An estimate is placed one expected duration after the previous boundary (not at the cumulative sum from the start),
# so one boundary on a real pause does not shift all estimates after it. Its cost is tol_s squared: a real pause
# or marker up to tol_s away from the expected place wins (metadata durations of a vinyl or cassette are often a few
# seconds off). open => 1: the recording ends inside the last track, its length does not count.
sub _fit_durations {
	my ($dur, $cands, $kind, $start, $end, $rate, %o) = @_;
	my $n = @$dur;
	# scaling: a recording can be a little faster/slower (turntable), expected lengths are scaled to the total
	my $exp = 0;
	$exp += $_ for @$dur;
	my $scale = !$o{open} && $exp > 0 ? ($end - $start) / $exp : 1;
	$scale = 1 if $scale < 0.8 || $scale > 1.25;    # very different: do not scale (missing/extra tracks)
	my @d = map { $_ * $scale } @$dur;

	my @pts = (@$cands);
	my $INF = 9**9**9;
	my $pen = (($o{tol_s} // 8) * ($rate || 48000)) ** 2;
	# dp[j]{i}: [lowest cost, position] when boundary j is on candidate i (i = -1: the estimate after the best predecessor)
	my (@dp, @bk);
	for my $j (1 .. $n - 1) {
		for my $i (0 .. $#pts, -1) {
			my ($best, $bi, $bpos) = ($INF, undef, undef);
			my @prev = $j == 1 ? ([ undef, 0, $start ]) : map { [ $_, @{ $dp[ $j - 1 ]{$_} } ] } keys %{ $dp[ $j - 1 ] };
			for my $pv (@prev) {
				my ($p, $pc, $ppos) = @$pv;
				my ($pos, $c);
				if ($i < 0) {
					$pos = $ppos + $d[ $j - 1 ];
					$c = $pc + $pen;
				}
				else {
					$pos = $pts[$i];
					next if $ppos >= $pos;
					next if defined $p && $p >= 0 && $p >= $i;
					$c = $pc + ($pos - $ppos - $d[ $j - 1 ]) ** 2;
				}
				next if $pos >= $end;
				($best, $bi, $bpos) = ($c, $p, $pos) if $c < $best;
			}
			next if $best >= $INF;
			$dp[$j]{$i} = [ $best, $bpos ];
			$bk[$j]{$i} = $bi;
		}
	}
	return () unless $n > 1 && $dp[ $n - 1 ];
	my ($bestc, $last) = ($INF, undef);
	for my $i (keys %{ $dp[ $n - 1 ] }) {
		my ($c, $pos) = @{ $dp[ $n - 1 ]{$i} };
		$c += ($end - $pos - $d[-1]) ** 2 unless $o{open};
		($bestc, $last) = ($c, $i) if $c < $bestc;
	}
	my @sel;
	my $i = $last;
	for (my $j = $n - 1; $j >= 1; $j--) {
		my $pos = $dp[$j]{$i}[1];
		unshift @sel, [ int($pos), $i < 0 ? 'estimate' : $kind->{ $pts[$i] } ];
		$i = $bk[$j]{$i};
	}
	return @sel;
}

1;
