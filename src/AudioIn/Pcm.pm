package Plugins::AudioIn::Pcm;

# PCM helper functions, pure Perl.
# The internal format is always stereo S24_3LE (6 B per frame): everything that comes from the input is converted to it
# (a choice of channel pair, or mono doubled into both channels), without changing sample values (16 bit is
# padded with zeros, 32 bit loses only the lowest byte, which carries zeros with 24-bit AD converters).
# Levels are computed from the top 16 bits of each sample: enough for the meter and silence detection
# (~96 dB dynamics), and faster because unpack runs in C.

use strict;
use warnings;

use constant FRAME_BYTES => 6;
use constant FULL_SCALE  => 32768;

our %SAMPLE_BYTES = (S16_LE => 2, S24_3LE => 3, S24_LE => 4, S32_LE => 4);

sub sample_bytes { my ($fmt) = @_; return $SAMPLE_BYTES{$fmt} }

# Bytes per input frame for a format and channel count.
sub in_frame_bytes {
	my ($fmt, $channels) = @_;
	my $sb = $SAMPLE_BYTES{$fmt} or return undef;
	return $sb * ($channels || 2);
}

# One sample (bytes in format $fmt) -> 3 bytes S24_3LE.
sub _sample_to_s24 {
	my ($fmt) = @_;
	return sub { "\0" . $_[0] } if $fmt eq 'S16_LE';
	return sub { $_[0] } if $fmt eq 'S24_3LE';
	return sub { substr($_[0], 1, 3) } if $fmt eq 'S32_LE';
	return sub { substr($_[0], 0, 3) } if $fmt eq 'S24_LE';    # 24 bits in the lower 3 bytes of 4
	die "Pcm: unknown format $fmt\n";
}

# converter(fmt => 'S24_3LE', channels => 2, left => 0, right => 1)
# -> sub($bytes) -> stereo S24_3LE. left/right are channel indexes (0-based); mono = the same index.
# An incomplete frame at the end is kept for the next call.
sub converter {
	my (%o) = @_;
	my $fmt = $o{fmt} || 'S24_3LE';
	my $ch  = $o{channels} || 2;
	my $l   = $o{left}  // 0;
	my $r   = $o{right} // ($ch > 1 ? 1 : 0);
	my $sb  = $SAMPLE_BYTES{$fmt} or die "Pcm: unknown format $fmt\n";
	die "Pcm: channel out of range\n" if $l < 0 || $r < 0 || $l >= $ch || $r >= $ch;
	my $ifb = $sb * $ch;
	my $part = '';

	# fast paths for the most common cases
	if ($ch == 2 && $l == 0 && $r == 1) {
		my $fast;
		$fast = sub { $_[0] } if $fmt eq 'S24_3LE';
		$fast = sub { my $d = $_[0]; $d =~ s/(..)/\0$1/gs; $d } if $fmt eq 'S16_LE';
		$fast = sub { my $d = $_[0]; $d =~ s/.(...)/$1/gs; $d } if $fmt eq 'S32_LE';
		$fast = sub { my $d = $_[0]; $d =~ s/(...)./$1/gs; $d } if $fmt eq 'S24_LE';
		return sub {
			my $d = $part . (defined $_[0] ? $_[0] : '');
			my $rest = length($d) % $ifb;
			$part = $rest ? substr($d, -$rest, $rest, '') : '';
			return $fast->($d);
		};
	}

	my $conv = _sample_to_s24($fmt);
	return sub {
		my $d = $part . (defined $_[0] ? $_[0] : '');
		my $frames = int(length($d) / $ifb);
		$part = substr($d, $frames * $ifb);
		my $out = '';
		for my $i (0 .. $frames - 1) {
			my $base = $i * $ifb;
			$out .= $conv->(substr($d, $base + $l * $sb, $sb)) . $conv->(substr($d, $base + $r * $sb, $sb));
		}
		return $out;
	};
}

# The top 16 bits of all samples of a stereo S24_3LE block: (L0, R0, L1, R1, ...).
sub top16 { return unpack('(x s<)*', $_[0]) }

# levels($s24) -> { frames, peak => [l, r], sumsq => [l, r], clip => n } (values in the 16-bit scale)
sub levels {
	my ($data) = @_;
	my @v = top16($data);
	my ($pl, $pr, $sl, $sr, $clip) = (0, 0, 0, 0, 0);
	for (my $i = 0; $i < @v; $i += 2) {
		my ($a, $b) = ($v[$i], $v[$i + 1]);
		$clip++ if $a >= 32767 || $a <= -32768 || $b >= 32767 || $b <= -32768;
		$a = -$a if $a < 0;
		$b = -$b if $b < 0;
		$pl = $a if $a > $pl;
		$pr = $b if $b > $pr;
		$sl += $a * $a;
		$sr += $b * $b;
	}
	return { frames => int(@v / 2), peak => [ $pl, $pr ], sumsq => [ $sl, $sr ], clip => $clip };
}

# A value in the 16-bit scale -> dBFS (rounded to 0.1); 0 -> undef (silence, -inf).
sub dbfs {
	my ($v) = @_;
	return undef unless defined $v && $v > 0;
	return sprintf('%.1f', 20 * log($v / FULL_SCALE) / log(10)) + 0;
}

sub rms_dbfs {
	my ($sumsq, $n) = @_;
	return undef unless $n && $sumsq > 0;
	return dbfs(sqrt($sumsq / $n));
}

# Packing raw numbers into S24_3LE (for tests and the generator): (L0, R0, ...) in the 24-bit scale.
sub pack_s24 {
	my (@v) = @_;
	return join '', map { my $x = $_ < 0 ? $_ + (1 << 24) : $_; pack('Cv', $x & 0xFF, $x >> 8) } @v;
}

1;
