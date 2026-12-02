use strict;
use warnings;
use Test::More;

use Plugins::AudioIn::Ring;

my $fr = sub { join '', map { pack('a6', sprintf('%06d', $_)) } @_ };    # frame = 6 digits of the sequence number

my $r = Plugins::AudioIn::Ring->new(frames => 10, frame_bytes => 6);
is($r->head, 0, 'empty: head 0');
is($r->tail, 0, 'empty: tail 0');
my ($d, $from) = $r->read(0, 5);
is($d, '', 'empty: nothing to read');

is($r->write($fr->(0 .. 3)), 4, 'write 4 frames');
($d, $from) = $r->read(0, 10);
is($d, $fr->(0 .. 3), 'read all');
is($from, 0, 'od 0');
($d, $from) = $r->read(2, 1);
is($d, $fr->(2), 'read one from the middle');

# an incomplete frame is kept for the next write
is($r->write(substr($fr->(4), 0, 4)), 0, 'half a frame: 0 written');
is($r->write(substr($fr->(4), 4) . $fr->(5)), 2, 'the rest + one more');
is($r->head, 6, 'head 6');

# overflow: capacity 10, write up to 15
$r->write($fr->(6 .. 15));
is($r->head, 16, 'head 16');
is($r->tail, 6, 'tail 6 (the oldest available)');
($d, $from) = $r->read(2, 3);
is($from, 6, 'a position below tail moves to tail');
is($d, $fr->(6 .. 8), 'data from tail');
($d, $from) = $r->read(8, 100);
is($d, $fr->(8 .. 15), 'reading across the buffer edge (wrap)');
($d, $from) = $r->read(16, 5);
is($d, '', 'no data at head');
($d, $from) = $r->read(20, 5);
is($d, '', 'no data above head');

# a write larger than the capacity at once
my $r2 = Plugins::AudioIn::Ring->new(frames => 4, frame_bytes => 6);
$r2->write($fr->(0 .. 9));
is($r2->head, 10, 'large write: head');
($d) = $r2->read(0, 10);
is($d, $fr->(6 .. 9), 'large write: the last 4 stay');

eval { Plugins::AudioIn::Ring->new(frames => 0) };
like($@, qr/frames/, 'capacity 0 is not allowed');

done_testing;
