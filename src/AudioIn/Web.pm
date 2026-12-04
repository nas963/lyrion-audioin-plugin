package Plugins::AudioIn::Web;

# The plugin web page: /plugins/AudioIn/index.html (data and commands go via JSON-RPC)
# and the item in the Extras menu of the classic web UI. Texts: all PLUGIN_AUDIOIN_UI_* / _ERR_* tokens go into
# the page as JSON (server language), JS uses t('UI_...').

use strict;
use warnings;
use utf8;

use File::Basename ();
use File::Spec ();
use JSON::PP ();

use constant PAGE => 'plugins/AudioIn/index.html';

my $DIR = File::Basename::dirname(__FILE__);

sub ui_tokens {
	my ($file) = @_;
	$file //= File::Spec->catfile($DIR, 'strings.txt');
	open my $fh, '<:encoding(UTF-8)', $file or return ();
	my @t;
	while (my $l = <$fh>) {
		push @t, $1 if $l =~ /^(PLUGIN_AUDIOIN(?:_\w+)?)\s*$/;
	}
	close $fh;
	return @t;
}

sub html_json {
	my ($data) = @_;
	my $j = JSON::PP->new->ascii->canonical->encode($data);
	$j =~ s/</\\u003c/g;
	$j =~ s/>/\\u003e/g;
	$j =~ s/&/\\u0026/g;
	return $j;
}

sub ui_strings {
	my ($string, @tokens) = @_;
	my %s;
	for my $tok (@tokens) {
		(my $key = $tok) =~ s/^PLUGIN_AUDIOIN_?//;
		$key = 'TITLE' if $key eq '';
		next if $key ne 'TITLE' && $key !~ /^(?:UI|ERR)_/;
		$s{$key} = $string->($tok);
	}
	return \%s;
}

sub _stamp {
	my $m = 0;
	for my $f (qw(audioin.js audioin.css folderpick.js)) {
		my $t = (stat File::Spec->catfile($DIR, 'HTML', 'EN', 'plugins', 'AudioIn', $f))[9];
		$m = $t if $t && $t > $m;
	}
	return $m;
}

# Session cover: plugins/AudioIn/cover/<id>[.<anything>][_WxH[_m]].jpg (Material adds a size suffix).
# The dot after the id breaks the name that the LMS resizer looks for, the same as with AudioCD.
# Now-playing art: plugins/AudioIn/art/<id>.<stamp>.<vinyl|cassette>[-still][_WxH[_m]].svg, drawn by Art.pm into
# the session folder (art-<kind>[-still].svg) and redrawn when the stamp changes.
use constant ART_RE => qr{^plugins/AudioIn/art/(\d{8}-\d{6}(?:-\d+)?)\.(\d+)\.(vinyl|cassette)(-still)?(?:_[0-9]{1,4}x[0-9]{1,4}(?:_[a-z])?)?\.svg\z};

sub art_file {
	my ($path, $sessions) = @_;
	(my $p = $path // '') =~ s{^/+}{};
	return undef unless $p =~ ART_RE && $sessions;
	my ($id, $stamp, $kind, $still) = ($1, $2, $3, $4 ? 1 : 0);
	my $s = $sessions->get($id) or return undef;
	my $cover = $sessions->cover_path($s);
	my $dir = File::Basename::dirname($cover);
	my $f = File::Spec->catfile($dir, "art-$kind" . ($still ? '-still' : '') . '.svg');
	require Plugins::AudioIn::Art;
	my $mark = "<!-- $stamp d$Plugins::AudioIn::Art::DRAWING -->";
	my $have = 0;
	if (-f $f && open(my $in, '<:utf8', $f)) {
		local $/;
		my $x = <$in>;
		close $in;
		$have = index($x, $mark) >= 0;
	}
	unless ($have) {
		require Plugins::AudioIn::Art;
		my $jpeg;
		if (-f $cover && open(my $c, '<:raw', $cover)) { local $/; $jpeg = <$c>; close $c }
		my $m = $s->{meta} || {};
		my $svg = Plugins::AudioIn::Art::svg(kind => $kind, still => $still, cover => $jpeg, artist => $m->{artist}, title => $m->{album});
		open(my $out, '>:utf8', "$f.tmp") or return undef;
		print $out $svg, "$mark
";
		close $out;
		rename("$f.tmp", $f) or return undef;
	}
	return $f;
}

use constant COVER_RE => qr{^plugins/AudioIn/cover/(\d{8}-\d{6}(?:-\d+)?)(?:\.\d+)?(?:_[0-9]{1,4}x[0-9]{1,4}(?:_[a-z])?)?\.jpg\z};

sub cover_file {
	my ($path, $sessions) = @_;
	(my $p = $path // '') =~ s{^/+}{};
	return undef unless $p =~ COVER_RE && $sessions;
	my $s = $sessions->get($1) or return undef;
	my $f = $sessions->cover_path($s);
	return -f $f ? $f : undef;
}

sub init {
	my ($class, %a) = @_;
	my $sessions = $a{sessions};
	require Slim::Utils::Strings;
	require Slim::Web::HTTP;
	require Slim::Web::Pages;

	Slim::Web::Pages->addPageFunction(PAGE, sub {
		my ($client, $params) = @_;
		$params->{audioinData} = html_json({
			strings => ui_strings(sub { Slim::Utils::Strings::string($_[0]) }, ui_tokens()),
			player  => $client ? $client->id : undef,
		});
		$params->{audioinStamp} = _stamp();
		($params->{audioinLang} = lc(Slim::Utils::Strings::getLanguage() // 'en')) =~ tr/_/-/;
		return Slim::Web::HTTP::filltemplatefile(PAGE, $params);
	});
	my $generic = File::Spec->catfile($DIR, 'HTML', 'EN', 'plugins', 'AudioIn', 'audioin-icon.png');
	Slim::Web::Pages->addRawDownload(ART_RE, sub { art_file($_[0], $sessions) // $generic },
		sub { art_file($_[0], $sessions) ? 'image/svg+xml' : 'image/png' });
	Slim::Web::Pages->addRawDownload(COVER_RE, sub { cover_file($_[0], $sessions) // $generic },
		sub { cover_file($_[0], $sessions) ? 'image/jpeg' : 'image/png' });
	# Icon: LMS does not serve a static .png from the plugin folder without a size suffix (with a suffix the
	# resizer shrinks it); this route covers both forms (audioin-icon.png, audioin-icon_WxH[_m].png).
	Slim::Web::Pages->addRawDownload(qr{^plugins/AudioIn/audioin-icon(?:_[0-9]{1,4}x[0-9]{1,4}(?:_[a-z])?)?\.png\z},
		sub { $generic }, 'image/png');
	Slim::Web::Pages->addPageLinks('plugins', { PLUGIN_AUDIOIN => PAGE });
	return;
}

1;
