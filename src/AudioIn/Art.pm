package Plugins::AudioIn::Art;

# Now-playing artwork for the live input: an animated record (vinyl) or cassette (cassette), drawn as SVG.
# The album cover, when there is one, is the record's label or the cassette's label picture; it is embedded as a
# data: URI, because an SVG shown through <img> or a CSS background may not load anything outside itself.
# still => 1 draws the same picture without the animation (the player is paused).
# Pure Perl, no LMS: svg(kind => 'vinyl'|'cassette', still => 0|1, cover => $jpeg_bytes, title => .., artist => ..)

use strict;
use warnings;

use MIME::Base64 ();

our %KINDS = (vinyl => 1, cassette => 1);
our $DRAWING = 2;    # bump when the drawing changes: pictures cached in the session folders are redrawn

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

sub _reel {
	my ($cx, $tape) = @_;
	my $spokes = join '', map {
		my $a = $_ * 3.14159265 / 3;
		sprintf('<line x1="%.1f" y1="%.1f" x2="%.1f" y2="%.1f" stroke="#ddd" stroke-width="9" stroke-linecap="round"/>',
			$cx + 22 * cos($a), 640 + 22 * sin($a), $cx + 44 * cos($a), 640 + 44 * sin($a));
	} 0 .. 5;
	return <<"SVG";
<circle cx="$cx" cy="640" r="$tape" fill="#3b2a1e"/>
<g class="reel">
<circle cx="$cx" cy="640" r="58" fill="#f2f2f2" stroke="#bbb" stroke-width="3"/>
<circle cx="$cx" cy="640" r="44" fill="#2a2a2a"/>
$spokes
<circle cx="$cx" cy="640" r="12" fill="#f2f2f2"/>
<rect x="@{[ $cx - 4 ]}" y="590" width="8" height="18" rx="2" fill="#bbb"/>
</g>
SVG
}

sub _cassette {
	my ($img, $o) = @_;
	my $pic = $img
		? qq{<clipPath id="pic"><rect x="150" y="330" width="150" height="150" rx="6"/></clipPath><image x="150" y="330" width="150" height="150" preserveAspectRatio="xMidYMid slice" clip-path="url(#pic)" href="$img"/>}
		: '';
	my $tx = $img ? 330 : 160;
	my $artist = _x(_cut($o->{artist}, $img ? 26 : 34));
	my $title = _x(_cut($o->{title}, $img ? 28 : 36));
	my $l = _reel(345, 112);
	my $r = _reel(655, 78);
	return <<"SVG";
<rect x="84" y="262" width="832" height="536" rx="34" fill="#000" opacity="0.45"/>
<rect x="80" y="250" width="840" height="530" rx="34" fill="#2b2d31" stroke="#45484e" stroke-width="4"/>
<rect x="120" y="290" width="760" height="420" rx="18" fill="#e9e3d3"/>
<rect x="120" y="290" width="760" height="22" rx="10" fill="#c7402f"/>
$pic
<text x="$tx" y="380" font-size="40" font-weight="700" fill="#2a2a2a">$artist</text>
<text x="$tx" y="436" font-size="34" fill="#444">$title</text>
<clipPath id="win"><rect x="250" y="560" width="500" height="160" rx="70"/></clipPath>
<rect x="250" y="560" width="500" height="160" rx="70" fill="#1b1b1b"/>
<g clip-path="url(#win)">
$l
$r
<rect x="345" y="696" width="310" height="24" fill="#3b2a1e"/>
</g>
<rect x="250" y="560" width="500" height="160" rx="70" fill="none" stroke="#888" stroke-width="3"/>
<path d="M230 780 L270 730 H730 L770 780 Z" fill="#202226" stroke="#45484e" stroke-width="3"/>
<circle cx="330" cy="758" r="11" fill="#111"/>
<circle cx="670" cy="758" r="11" fill="#111"/>
<circle cx="120" cy="290" r="9" fill="#555"/><circle cx="880" cy="290" r="9" fill="#555"/>
SVG
}

1;
