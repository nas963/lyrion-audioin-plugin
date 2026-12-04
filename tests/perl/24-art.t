use strict;
use warnings;
use utf8;
use Test::More;
use lib 't/lib';
use Plugins::AudioIn::Art;

my $v = Plugins::AudioIn::Art::svg(kind => 'vinyl', artist => 'A & B', title => '<Side>');
like($v, qr/^<\?xml/, 'vinyl: an SVG document');
like($v, qr/\.disc\{animation:spin/, 'vinyl: the record spins');
like($v, qr/A &amp; B/, 'names are escaped');
like($v, qr/&lt;Side&gt;/, 'title escaped');
unlike($v, qr/data:image/, 'no cover: no embedded picture');

my $c = Plugins::AudioIn::Art::svg(kind => 'cassette', cover => "\xff\xd8jpeg", still => 1);
like($c, qr/data:image\/jpeg;base64,/, 'cassette: the cover is embedded (an SVG image may not load anything else)');
unlike($c, qr/animation:/, 'still: no animation');
like(Plugins::AudioIn::Art::svg(kind => 'cassette'), qr/\.reel\{animation:spin/, 'cassette: the reels spin');
like(Plugins::AudioIn::Art::svg(kind => 'bogus'), qr/\.disc\{/, 'an unknown kind falls back to the record');

my $long = Plugins::AudioIn::Art::svg(kind => 'vinyl', artist => 'x' x 80);
unlike($long, qr/x{30}/, 'long names are shortened');
done_testing;
