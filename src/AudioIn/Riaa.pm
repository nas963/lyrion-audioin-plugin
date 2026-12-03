package Plugins::AudioIn::Riaa;

# EXPERIMENTAL software RIAA playback equalization, for a turntable connected to a card input WITHOUT a phono
# preamp (the card must give ~40 dB of clean gain, ideally into a 47 kOhm load). Applied in the capture helper to
# the S24_3LE stream, before the ring, so listening, the meter and recordings all get the corrected sound.
#
# Curve: RIAA 3180/318/75 us, H(s) = (1 + s*T2) / ((1 + s*T1)(1 + s*T3)), optional IEC 7950 us rumble high-pass
# s*T4 / (1 + s*T4). Matched-z with a fitted extra zero (see new); gain normalized to 0 dB at 1 kHz
# (so +19.3 dB at 20 Hz and -19.6 dB at 20 kHz).
#
# new(rate => 96000, mode => 'riaa' | 'riaa_iec') ; process($s24) -> ($s24_out, $clipped_samples) ; reset
# Pure Perl (see tests/perl/23-riaa.t for the curve and the cost).

use strict;
use warnings;

use constant { T1 => 3180e-6, T2 => 318e-6, T3 => 75e-6, T4 => 7950e-6, PI => 3.14159265358979 };

our @MODES = qw(off riaa riaa_iec);

sub new {
	my ($class, %o) = @_;
	my $rate = $o{rate} or die "no_rate\n";
	my $mode = $o{mode} // 'riaa';
	die "bad_mode\n" unless $mode eq 'riaa' || $mode eq 'riaa_iec';
	my $self = bless { rate => $rate, mode => $mode }, $class;
	# matched-z: poles and the 318 us zero mapped with exp(-1 / (T * fs)), plus one extra real zero that
	# replaces what the bilinear transform would put at Nyquist; it is fitted here against the analog curve
	# (max error ~0.33 dB at 44.1 kHz, ~0.2 dB at 48 kHz, ~0.01 dB at 96 kHz, 20 Hz - 20 kHz).
	my ($p1, $p3, $z2) = map { exp(-1 / ($_ * $rate)) } T1, T3, T2;
	$self->{bq} = [ 1, -$z2, 0, -($p1 + $p3), $p1 * $p3 ];
	my @f = (20, 50, 100, 500, 2000, 5000, 10000, 15000, 20000);
	my @want = map { _analog($_) / _analog(1000) } @f;
	my ($best, $bz) = (1e9, 0);
	for (my $zz = -0.5; $zz <= 0.2; $zz += 0.001) {
		$self->{bq} = [ 1, -($z2 + $zz), $z2 * $zz, -($p1 + $p3), $p1 * $p3 ];
		my $r1k = $self->_raw(1000);
		my $err = 0;
		for my $n (0 .. $#f) {
			next if $f[$n] >= $rate / 2;
			my $e = abs(log($self->_raw($f[$n]) / $r1k / $want[$n]));
			$err = $e if $e > $err;
		}
		($best, $bz) = ($err, $zz) if $err < $best;
	}
	$self->{bq} = [ 1, -($z2 + $bz), $z2 * $bz, -($p1 + $p3), $p1 * $p3 ];
	$self->{hp} = [ 1, -1, -exp(-1 / (T4 * $rate)) ] if $mode eq 'riaa_iec';
	my $g = $self->response(1000);
	$self->{gain} = 1 / $g;
	$self->reset;
	return $self;
}

sub reset {
	my ($self) = @_;
	$self->{st} = [ [ 0, 0, 0 ], [ 0, 0, 0 ] ];    # per channel: biquad z1, z2, high-pass z1
	return;
}

sub _analog {
	my ($f) = @_;
	my $w = 2 * PI * $f;
	return sqrt((1 + ($w * T2) ** 2) / ((1 + ($w * T1) ** 2) * (1 + ($w * T3) ** 2)));
}

sub _raw { my ($self, $f) = @_; local $self->{gain} = 1; local $self->{hp}; return $self->response($f) }

# |H| at $f Hz, normalized to 1 at 1 kHz once new() is done.
sub response {
	my ($self, $f) = @_;
	my $w = 2 * PI * $f / $self->{rate};
	my ($c1, $s1, $c2, $s2) = (cos($w), -sin($w), cos(2 * $w), -sin(2 * $w));    # z^-1, z^-2
	my ($b0, $b1, $b2, $a1, $a2) = @{ $self->{bq} };
	my ($nr, $ni) = ($b0 + $b1 * $c1 + $b2 * $c2, $b1 * $s1 + $b2 * $s2);
	my ($dr, $di) = (1 + $a1 * $c1 + $a2 * $c2, $a1 * $s1 + $a2 * $s2);
	my $h = sqrt(($nr * $nr + $ni * $ni) / ($dr * $dr + $di * $di));
	if (my $hp = $self->{hp}) {
		my ($h0, $h1, $g1) = @$hp;
		my ($pr, $pi) = ($h0 + $h1 * $c1, $h1 * $s1);
		my ($qr, $qi) = (1 + $g1 * $c1, $g1 * $s1);
		$h *= sqrt(($pr * $pr + $pi * $pi) / ($qr * $qr + $qi * $qi));
	}
	return $h * ($self->{gain} // 1);
}

# S24_3LE stereo in, S24_3LE stereo out; samples beyond full scale are clipped and counted.
sub process {
	my ($self, $data) = @_;
	my @v = map { unpack('l<', "\0$_") / 256 } unpack('(a3)*', $data);
	my ($b0, $b1, $b2, $a1, $a2) = @{ $self->{bq} };
	my ($h0, $h1, $g1) = $self->{hp} ? @{ $self->{hp} } : ();
	my $hp = $self->{hp} ? 1 : 0;
	my $g = $self->{gain};
	my $clip = 0;
	for my $ch (0, 1) {
		my ($z1, $z2, $y1) = @{ $self->{st}[$ch] };
		for (my $i = $ch; $i < @v; $i += 2) {
			my $x = $v[$i] * $g;
			my $y = $b0 * $x + $z1;    # transposed direct form II
			$z1 = $b1 * $x - $a1 * $y + $z2;
			$z2 = $b2 * $x - $a2 * $y;
			if ($hp) {
				my $o = $h0 * $y + $y1;
				$y1 = $h1 * $y - $g1 * $o;
				$y = $o;
			}
			$y = int($y + ($y < 0 ? -0.5 : 0.5));
			if    ($y > 8388607)  { $y = 8388607;  $clip++ }
			elsif ($y < -8388608) { $y = -8388608; $clip++ }
			$v[$i] = $y;
		}
		$self->{st}[$ch] = [ $z1, $z2, $y1 ];
	}
	return (join('', map { substr(pack('l<', $_ * 256), 1) } @v), $clip);
}

1;
