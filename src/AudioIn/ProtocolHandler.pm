package Plugins::AudioIn::ProtocolHandler;

# audioin://live: the input sound as an endless stream for the player.
#
# Findings from the LMS 9.1.1 source (Slim/Player/Song.pm open, TranscodingHelper.pm):
# - For a remote handler Song::open offers stream modes ['I', 'R']. The rule in custom-convert.conf has only
#   capability R, so LMS does not open the handler (new is not called) but runs the command with $URL$:
#   `[audioin-tap] $URL$ | [flac] ...`. [audioin-tap] is looked up in Bin/ of the plugin folder
#   (PluginManager adds Bin to findbin), and the rules are read from the plugin's custom-convert.conf.
# - $SAMPLERATE$/$SAMPLESIZE$/$CHANNELS$ come from the RemoteTrack (samplerate, samplesize, channels),
#   which getNextTrack fills in from the current input state.
# - Type 'ain' is in the plugin's custom-types.conf (category audio), so the item is a track, not a list.
#
# The Plugin provides the input state: Plugins::AudioIn::ProtocolHandler->set_info(sub -> {rate, title, ...}).

use strict;
use warnings;
use utf8;

use base qw(Slim::Player::Protocols::File);

use Slim::Schema::RemoteTrack;
use Slim::Utils::Log;

my $log = logger('plugin.audioin');
my $INFO = sub { {} };

# Item duration: LMS (StreamingController::_CheckPaused) STOPS a remote stream of unknown duration
# as soon as the player buffer fills during a pause (it assumes radio). With a known duration it leaves it
# paused: the pipe stands still, audioin-tap stays at its position in the ring and Play continues (timeshift).
# So the stream has no duration while it plays (the UIs show only the elapsed time) and LIVE_SECS while
# paused (Plugin::_on_pause sets it on the song).
use constant LIVE_SECS => 24 * 3600;

sub set_info { my ($class, $cb) = @_; $INFO = $cb if ref $cb eq 'CODE'; return }

my $OPENER;    # sub($done->($ok)): opens the input (Plugin)
sub set_opener { my ($class, $cb) = @_; $OPENER = $cb if ref $cb eq 'CODE'; return }

sub url_for {
	my ($class, %o) = @_;
	my @q;
	push @q, "delay=$o{delay}" if defined $o{delay};
	push @q, "pos=$o{pos}" if defined $o{pos};
	push @q, "t=$o{t}" if defined $o{t};    # only so that every Listen is a new item (a new reader start)
	return 'audioin://live' . (@q ? '?' . join('&', @q) : '');
}

sub is_ours { my ($class, $url) = @_; return defined $url && $url =~ m{^audioin://live(?:\?|\z)} ? 1 : 0 }

sub isRemote        { 1 }
sub canDirectStream { 0 }
sub canSeek         { 0 }
sub isAudio         { 1 }
sub getFormatForURL { 'ain' }
sub pathFromFileURL { '' }
sub new             { undef }    # LMS goes via the command (capability R), never directly

sub getMetadataFor {
	my ($class, $client, $url) = @_;
	my $i = eval { $INFO->($client) } || {};
	return {
		title    => $i->{title} // 'Audio In',
		artist   => $i->{artist},
		album    => $i->{album},
		cover    => $i->{cover} // '/plugins/AudioIn/audioin-icon.png',
		icon     => $i->{cover} // '/plugins/AudioIn/audioin-icon.png',
		duration => 0,
		type     => $i->{rate} ? sprintf('PCM %d/%g', 24, $i->{rate} / 1000) : 'PCM',
		samplerate => $i->{rate},
		samplesize => 24,
		bitrate  => $i->{rate} ? sprintf('%d kbps', $i->{rate} * 48 / 1000) : undef,
	};
}

sub getIcon { '/plugins/AudioIn/audioin-icon.png' }

# Before the start: the input must be open; the RemoteTrack gets the input format.
sub getNextTrack {
	my ($class, $song, $successCb, $errorCb) = @_;
	my $track = $song->currentTrack;
	my $url = $track->url;
	my $i = eval { $INFO->() } || {};
	unless ($i->{open} && $i->{rate}) {
		return $errorCb->('PLUGIN_AUDIOIN_NOT_OPEN', $url) unless $OPENER;
		$log->info("$url: the input is closed, opening it");
		return $OPENER->(sub {
			my ($ok) = @_;
			return $class->getNextTrack($song, $successCb, $errorCb) if $ok && eval { $INFO->()->{open} };
			$log->warn("$url: the input could not be opened");
			$errorCb->('PLUGIN_AUDIOIN_NOT_OPEN', $url);
		});
	}
	my %attr = (CT => 'ain', SECS => 0, RATE => $i->{rate}, SAMPLESIZE => 24, CHANNELS => 2, ENDIAN => 0,
		TITLE => $i->{title} // 'Audio In');
	$attr{ARTIST} = $i->{artist} if defined $i->{artist};
	$attr{ALBUM}  = $i->{album}  if defined $i->{album};
	eval { Slim::Schema::RemoteTrack->updateOrCreate($track, \%attr); 1 } or $log->warn("$url: $@");
	return $successCb->();
}

1;
