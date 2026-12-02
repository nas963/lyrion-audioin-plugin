package Plugins::AudioIn::Ring;

# Ring buffer of PCM in memory (timeshift, pre-recording, readers that lag behind). Pure Perl.
#
# Positions are absolute frame numbers since the input was opened (0, 1, 2, ...), not bytes in the buffer.
# head = number of frames written; the oldest available frame is tail = max(0, head - capacity).
# A frame has a fixed size (6 B by default: stereo S24_3LE).
#
# new(frames => N, frame_bytes => 6)
# write($bytes)              writes whole frames (a remainder < frame_bytes is kept for the next write)
# read($pos, $max) -> ($bytes, $from)   at most $max frames from $pos; a $pos below tail is
#                                       moved to tail ($from is the real start), above head -> ''
# head, tail, capacity, frame_bytes

use strict;
use warnings;

sub new {
	my ($class, %o) = @_;
	my $fb = $o{frame_bytes} || 6;
	my $n  = int($o{frames} || 0);
	die "Ring: frames must be > 0\n" unless $n > 0;
	return bless {
		fb   => $fb,
		cap  => $n,
		buf  => "\0" x ($n * $fb),
		head => 0,
		part => '',
	}, $class;
}

sub capacity    { $_[0]{cap} }
sub frame_bytes { $_[0]{fb} }
sub head        { $_[0]{head} }

sub tail {
	my ($self) = @_;
	my $t = $self->{head} - $self->{cap};
	return $t > 0 ? $t : 0;
}

# Writes bytes; returns the number of whole frames written.
sub write {
	my ($self, $data) = @_;
	return 0 unless defined $data && length $data;
	my $fb = $self->{fb};
	if (length $self->{part}) {
		$data = $self->{part} . $data;
		$self->{part} = '';
	}
	my $frames = int(length($data) / $fb);
	my $rest = length($data) - $frames * $fb;
	$self->{part} = substr($data, -$rest) if $rest;
	return 0 unless $frames;

	# only the last cap frames are worth writing
	my $skip = 0;
	if ($frames > $self->{cap}) {
		$skip = $frames - $self->{cap};
	}
	my $pos = ($self->{head} + $skip) % $self->{cap};
	my $todo = $frames - $skip;
	my $off = $skip * $fb;
	while ($todo > 0) {
		my $n = $self->{cap} - $pos;
		$n = $todo if $n > $todo;
		substr($self->{buf}, $pos * $fb, $n * $fb) = substr($data, $off, $n * $fb);
		$off += $n * $fb;
		$todo -= $n;
		$pos = ($pos + $n) % $self->{cap};
	}
	$self->{head} += $frames;
	return $frames;
}

sub read {
	my ($self, $pos, $max) = @_;
	$pos = 0 unless defined $pos && $pos > 0;
	my $tail = $self->tail;
	$pos = $tail if $pos < $tail;
	my $avail = $self->{head} - $pos;
	return ('', $pos) if $avail <= 0 || !$max || $max <= 0;
	my $n = $avail < $max ? $avail : $max;
	my $fb = $self->{fb};
	my $i = $pos % $self->{cap};
	my $first = $self->{cap} - $i;
	if ($first >= $n) {
		return (substr($self->{buf}, $i * $fb, $n * $fb), $pos);
	}
	return (substr($self->{buf}, $i * $fb, $first * $fb) . substr($self->{buf}, 0, ($n - $first) * $fb), $pos);
}

1;
