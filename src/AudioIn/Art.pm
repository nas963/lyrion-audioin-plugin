package Plugins::AudioIn::Art;

# Now-playing artwork for the live input: an animated record (vinyl, drawn) or cassette (open-reel style reels), as SVG.
# The album cover, when there is one, is the record's label or the cassette's label picture; it is embedded as a
# data: URI, because an SVG shown through <img> or a CSS background may not load anything outside itself.
# still => 1 draws the same picture without the animation (the player is paused).
# Pure Perl, no LMS: svg(kind => 'vinyl'|'cassette', still => 0|1, cover => $jpeg_bytes, title => .., artist => ..)

use strict;
use warnings;

use MIME::Base64 ();

our %KINDS = (vinyl => 1, cassette => 1);
our $DRAWING = 5;    # bump when the drawing changes: pictures cached in the session folders are redrawn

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

# The cassette is drawn: a clear shell with open-reel style reels (a flange with three windows over the tape pack),
# so the turning is easy to see. The tape packs are plain circles and stay put; only the flanges turn.
sub _pt { my ($cx, $cy, $r, $a) = @_; my $t = $a * 3.14159265 / 180; return sprintf('%.1f %.1f', $cx + $r * cos($t), $cy + $r * sin($t)) }

sub _flange {
	my ($cx, $cy) = @_;
	my ($R, $wi, $wo, $hub) = (165, 62, 140, 40);
	my $d = sprintf('M%s A%d %d 0 1 1 %s A%d %d 0 1 1 %s Z', _pt($cx, $cy, $R, 0), $R, $R, _pt($cx, $cy, $R, 180), $R, $R, _pt($cx, $cy, $R, 0));
	$d .= sprintf(' M%s A%d %d 0 1 0 %s A%d %d 0 1 0 %s Z', _pt($cx, $cy, $hub, 0), $hub, $hub, _pt($cx, $cy, $hub, 180), $hub, $hub, _pt($cx, $cy, $hub, 0));
	for my $k (0 .. 2) {
		my $a0 = -90 + $k * 120 - 38;
		my $a1 = $a0 + 76;
		$d .= sprintf(' M%s A%d %d 0 0 1 %s L%s A%d %d 0 0 0 %s Z',
			_pt($cx, $cy, $wo, $a0), $wo, $wo, _pt($cx, $cy, $wo, $a1), _pt($cx, $cy, $wi, $a1 - 6), $wi, $wi, _pt($cx, $cy, $wi, $a0 + 6));
	}
	my $teeth = join '', map {
		my $a = $_ * 60;
		sprintf('<line x1="%s" y1="%s" x2="%s" y2="%s" stroke="#f4f6f8" stroke-width="8" stroke-linecap="round"/>',
			split(/ /, _pt($cx, $cy, 19, $a)), split(/ /, _pt($cx, $cy, 29, $a)));
	} 0 .. 5;
	return <<"SVG";
<g class="reel">
<path d="$d" fill-rule="evenodd" fill="url(#flange)" stroke="#9aa3ad" stroke-width="2"/>
<circle cx="$cx" cy="$cy" r="$R" fill="none" stroke="#7d8690" stroke-width="3"/>
<circle cx="$cx" cy="$cy" r="$hub" fill="none" stroke="#9aa3ad" stroke-width="5"/>
$teeth
<circle cx="$cx" cy="@{[ $cy - 150 ]}" r="5" fill="#c7402f"/>
</g>
SVG
}

sub _cassette {
	my ($img, $o) = @_;
	my $pic = $img
		? qq{<clipPath id="pic"><rect x="70" y="665" width="240" height="240" rx="10"/></clipPath><image x="70" y="665" width="240" height="240" preserveAspectRatio="xMidYMid slice" clip-path="url(#pic)" href="$img"/>}
		: '';
	my ($tx, $anchor) = $img ? (350, 'start') : (500, 'middle');
	my $artist = _x(_cut($o->{artist}, $img ? 22 : 32));
	my $title = _x(_cut($o->{title}, $img ? 26 : 38));
	my $l = _flange(300, 300);
	my $r = _flange(700, 300);
	my $screws = join '', map {
		my ($x, $y) = @$_;
		qq{<circle cx="$x" cy="$y" r="13" fill="#b89b5e" stroke="#7a6436" stroke-width="2"/><path d="M@{[ $x - 7 ]} $y h14 M$x @{[ $y - 7 ]} v14" stroke="#5c4b28" stroke-width="3"/>};
	} [88, 88], [912, 88], [88, 582], [912, 582], [500, 560];
	return <<"SVG";
<defs>
<pattern id="knurl" width="10" height="10" patternUnits="userSpaceOnUse"><rect width="10" height="10" fill="#c9d2dc"/><rect x="2" y="2" width="6" height="6" fill="#e4e9ef"/></pattern>
<linearGradient id="flange" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#f1f3f5"/><stop offset="1" stop-color="#c4cad1"/></linearGradient>
<linearGradient id="shell" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#e9eef3"/><stop offset="1" stop-color="#d3dbe4"/></linearGradient>
</defs>
<rect x="58" y="64" width="900" height="566" rx="26" fill="#000" opacity="0.5"/>
<rect x="50" y="52" width="900" height="566" rx="24" fill="url(#knurl)" stroke="#aeb8c3" stroke-width="3"/>
<rect x="100" y="100" width="800" height="400" rx="28" fill="url(#shell)" stroke="#b9c3ce" stroke-width="2"/>
<circle cx="300" cy="300" r="150" fill="#4a3426"/>
<circle cx="300" cy="300" r="150" fill="none" stroke="#5d4432" stroke-width="40" opacity="0.6"/>
<circle cx="700" cy="300" r="95" fill="#4a3426"/>
<circle cx="700" cy="300" r="95" fill="none" stroke="#5d4432" stroke-width="26" opacity="0.6"/>
<circle cx="300" cy="300" r="40" fill="#f4f6f8"/><circle cx="300" cy="300" r="29" fill="#2b2f33"/>
<circle cx="700" cy="300" r="40" fill="#f4f6f8"/><circle cx="700" cy="300" r="29" fill="#2b2f33"/>
<path d="M150 318 L150 548 Q150 572 174 574 L826 574 Q850 572 850 548 L795 318" fill="none" stroke="#4a3426" stroke-width="5"/>
$l
$r
<path d="M220 618 L262 520 H738 L780 618 Z" fill="#dde3ea" stroke="#aeb8c3" stroke-width="3"/>
<circle cx="150" cy="560" r="20" fill="#f4f6f8" stroke="#aeb8c3" stroke-width="3"/>
<circle cx="850" cy="560" r="20" fill="#f4f6f8" stroke="#aeb8c3" stroke-width="3"/>
<rect x="330" y="588" width="34" height="22" rx="6" fill="#8d97a2"/><rect x="636" y="588" width="34" height="22" rx="6" fill="#8d97a2"/>
<rect x="400" y="590" width="200" height="14" rx="7" fill="#b3bcc6"/>
$screws
$pic
<text x="$tx" y="760" text-anchor="$anchor" font-size="50" font-weight="700" fill="#eee">$artist</text>
<text x="$tx" y="828" text-anchor="$anchor" font-size="40" fill="#bbb">$title</text>
SVG
}

1;
