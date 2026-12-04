package Plugins::AudioIn::Art;

# Now-playing artwork for the live input: an animated record (vinyl, drawn) or cassette (a photo with turning reels), as SVG.
# The album cover, when there is one, is the record's label or the cassette's label picture; it is embedded as a
# data: URI, because an SVG shown through <img> or a CSS background may not load anything outside itself.
# still => 1 draws the same picture without the animation (the player is paused).
# Pure Perl, no LMS: svg(kind => 'vinyl'|'cassette', still => 0|1, cover => $jpeg_bytes, title => .., artist => ..)

use strict;
use warnings;

use MIME::Base64 ();

our %KINDS = (vinyl => 1, cassette => 1);
our $DRAWING = 4;    # bump when the drawing changes: pictures cached in the session folders are redrawn

sub _x {
	my ($s) = @_;
	$s = '' unless defined $s;
	$s =~ s/&/&amp;/g;
	$s =~ s/</&lt;/g;
	$s =~ s/>/&gt;/g;
	$s =~ s/"/&quot;/g;
	return $s;
}

sub _cut { my ($s, $n) = @_; $s = '' unless defined $s; return length $s > $n ? substr($s, 0, $n - 1) . "\x{2026}" : $s }

sub svg {
	my (%o) = @_;
	my $kind = $KINDS{ $o{kind} // '' } ? $o{kind} : 'vinyl';
	my $img = defined $o{cover} && length $o{cover} ? 'data:image/jpeg;base64,' . MIME::Base64::encode_base64($o{cover}, '') : undef;
	my $body = $kind eq 'cassette' ? _cassette($img, \%o) : _vinyl($img, \%o);
	my $anim = $o{still} ? '' : $kind eq 'cassette'
		? '.reel{animation:spin 2.4s linear infinite}'
		: '.disc{animation:spin 1.8s linear infinite}';
	return <<"SVG";
<?xml version="1.0" encoding="UTF-8"?>
<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 1000 1000" width="1000" height="1000">
<style>
\@keyframes spin{from{transform:rotate(0deg)}to{transform:rotate(360deg)}}
.disc,.reel{transform-box:fill-box;transform-origin:center}
$anim
text{font-family:'Segoe UI',Roboto,'Helvetica Neue',Arial,sans-serif}
</style>
<defs>
<radialGradient id="bg" cx="50%" cy="40%" r="75%"><stop offset="0" stop-color="#3a3a3a"/><stop offset="1" stop-color="#161616"/></radialGradient>
</defs>
<rect width="1000" height="1000" fill="url(#bg)"/>
$body
</svg>
SVG
}

sub _vinyl {
	my ($img, $o) = @_;
	my $grooves = join '', map { sprintf('<circle cx="500" cy="500" r="%d" fill="none" stroke="#%s" stroke-width="1.6"/>', $_, $_ % 3 ? '232323' : '2c2c2c') }
		grep { $_ % 6 == 0 } 186 .. 440;
	my $label = $img
		? qq{<clipPath id="lab"><circle cx="500" cy="500" r="170"/></clipPath><image x="330" y="330" width="340" height="340" preserveAspectRatio="xMidYMid slice" clip-path="url(#lab)" href="$img"/>}
		: '<circle cx="500" cy="500" r="170" fill="#b3352f"/><circle cx="500" cy="500" r="150" fill="none" stroke="#f4e9d8" stroke-opacity="0.5" stroke-width="2"/>'
			. sprintf('<text x="500" y="420" text-anchor="middle" font-size="22" font-weight="700" letter-spacing="4" fill="#f4e9d8">%s</text>', 'AUDIO IN')
			. sprintf('<text x="500" y="468" text-anchor="middle" font-size="30" font-weight="600" fill="#f4e9d8">%s</text>', _x(_cut($o->{artist}, 22)))
			. sprintf('<text x="500" y="560" text-anchor="middle" font-size="26" fill="#f4e9d8">%s</text>', _x(_cut($o->{title}, 24)))
			. '<text x="500" y="612" text-anchor="middle" font-size="20" fill="#f4e9d8" opacity="0.8">33 1/3 RPM</text>'
			. '<path d="M390 500 l-26 -14 v28 z" fill="#f4e9d8" opacity="0.8"/>';
	return <<"SVG";
<circle cx="500" cy="512" r="462" fill="#000" opacity="0.45"/>
<g class="disc">
<circle cx="500" cy="500" r="455" fill="#111"/>
$grooves
<circle cx="500" cy="500" r="452" fill="none" stroke="#2e2e2e" stroke-width="5"/>
<path d="M500 60 A440 440 0 0 1 760 145 L640 330 A220 220 0 0 0 500 285 Z" fill="#fff" opacity="0.06"/>
$label
<circle cx="500" cy="500" r="170" fill="none" stroke="#000" stroke-opacity="0.35" stroke-width="3"/>
<circle cx="500" cy="500" r="12" fill="#0b0b0b" stroke="#9a9a9a" stroke-width="3"/>
</g>
<path d="M500 45 A455 455 0 0 1 822 178 L500 500 Z" fill="#fff" opacity="0.05"/>
<path d="M500 955 A455 455 0 0 1 178 822 L500 500 Z" fill="#fff" opacity="0.035"/>
SVG
}

# The cassette is a photo (Art/cassette.jpg, 930x585, a clear cassette with white reels), shown 900 wide at (50, 49).
# The two reels are square crops of the same photo (Art/reel-l.jpg, reel-r.jpg) laid over it, clipped to a circle
# and turned; the numbers below are their place and size in the 1000x1000 picture.
my %PHOTO;
sub _photo {
	my ($name) = @_;
	return $PHOTO{$name} //= do {
		my $dir = __FILE__;
		$dir =~ s{[^/\\]+$}{};
		my $f = "${dir}Art/$name";
		my $b = '';
		if (open my $fh, '<:raw', $f) { local $/; $b = <$fh>; close $fh }
		'data:image/jpeg;base64,' . MIME::Base64::encode_base64($b, '');
	};
}

sub _reel {
	my ($n, $x, $y, $size, $r) = @_;
	my ($cx, $cy) = ($x + $size / 2, $y + $size / 2);
	my $img = _photo("reel-$n.jpg");
	return qq{<clipPath id="r$n"><circle cx="$cx" cy="$cy" r="$r"/></clipPath>}
		. qq{<g class="reel"><image x="$x" y="$y" width="$size" height="$size" clip-path="url(#r$n)" href="$img"/></g>};
}

sub _cassette {
	my ($img, $o) = @_;
	my $body = _photo('cassette.jpg');
	my $pic = $img
		? qq{<clipPath id="pic"><rect x="70" y="665" width="240" height="240" rx="10"/></clipPath><image x="70" y="665" width="240" height="240" preserveAspectRatio="xMidYMid slice" clip-path="url(#pic)" href="$img"/>}
		: '';
	my ($tx, $anchor) = $img ? (350, 'start') : (500, 'middle');
	my $artist = _x(_cut($o->{artist}, $img ? 22 : 32));
	my $title = _x(_cut($o->{title}, $img ? 26 : 38));
	my $l = _reel('l', 139.03, 129.32, 338.71, 165.5);
	my $r = _reel('r', 512.58, 124.48, 354.19, 173.2);
	return <<"SVG";
<rect x="56" y="62" width="900" height="566" rx="22" fill="#000" opacity="0.5"/>
<clipPath id="body"><rect x="50" y="49" width="900" height="566" rx="18"/></clipPath>
<image x="50" y="49" width="900" height="566" clip-path="url(#body)" href="$body"/>
$l
$r
$pic
<text x="$tx" y="760" text-anchor="$anchor" font-size="50" font-weight="700" fill="#eee">$artist</text>
<text x="$tx" y="828" text-anchor="$anchor" font-size="40" fill="#bbb">$title</text>
SVG
}

1;
