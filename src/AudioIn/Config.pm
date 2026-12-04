package Plugins::AudioIn::Config;

# Pure Perl, no LMS: folder for rips and prefs default values.

use strict;
use warnings;
use utf8;

use Encode ();

use constant AUDIOOS_CONF  => '/etc/audioos/audioos.conf';
use constant DEFAULTS_CONF => '/usr/local/lib/audioos/defaults.conf';
use constant FALLBACK_RIPS => '/var/lib/squeezeboxserver/AudioIn-Rips';

our %DEFAULTS = (
	source       => 'alsa',      # alsa | file (development)
	device       => '',          # hw:CARD=<id>,DEV=<n>
	format       => 'S24_3LE',
	rate         => 96000,
	channels     => 2,
	leftChannel  => 0,
	rightChannel => 1,
	testFile     => '',          # source 'file': path to a .flac/.wav
	ringMinutes  => 10,
	preroll      => 5,
	listenDelay  => 3,
	reaction     => 0.5,
	flacLevel    => 5,
	idleClose    => 10,          # min without listening/recording/meter -> the input closes
	sourceType   => 'vinyl',
	ripsDir      => '',
	libraryDir   => '',
	resTag       => 1,           # [24-96] in the album folder name
	replayGain   => 1,           # metaflac --add-replay-gain over the whole exported album
	riaa         => 'off',       # EXPERIMENTAL software phono EQ: off | riaa | riaa_iec (Riaa.pm)
);

# Reads a KEY=value file (shell style). A missing file gives {}. Values are character strings
# (UTF-8 is decoded; invalid UTF-8 stays as it is), bytes only at the boundary with the fs (Naming::fs_bytes).
sub parse_env_file {
	my ($path) = @_;
	my %kv;
	return \%kv unless defined $path && open(my $fh, '<', $path);

	while (my $line = <$fh>) {
		$line =~ s/\r?\n\z//;
		$line =~ s/\A\s+//;
		next if $line eq '' || $line =~ /\A#/;
		$line =~ s/\Aexport\s+//;
		next unless $line =~ /\A([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)\z/;
		my ($key, $val) = ($1, $2);

		if ($val =~ /\A"([^"]*)"/ || $val =~ /\A'([^']*)'/) {
			$val = $1;
		} else {
			$val =~ s/\s+#.*\z//;    # comment at the end of the line
			$val =~ s/\s+\z//;
		}
		my $dec = eval { Encode::decode('UTF-8', $val, Encode::FB_CROAK | Encode::LEAVE_SRC) };
		$val = $dec if defined $dec;
		$kv{$key} = $val;
	}
	close $fh;
	return \%kv;
}

# audioos.conf > defaults.conf > built-in defaults.
sub default_rips_dir {
	my (%opt) = @_;
	my @files = (
		$opt{audioos_conf}  // AUDIOOS_CONF,
		$opt{defaults_conf} // DEFAULTS_CONF,
	);
	for my $file (@files) {
		my $val = parse_env_file($file)->{AUDIOIN_RIPS_DIR};
		return $val if defined $val && length $val;
	}
	return FALLBACK_RIPS;
}

# A non-empty pref wins; otherwise the default.
sub rips_dir {
	my ($pref, %opt) = @_;
	return $pref if defined $pref && length $pref;
	return default_rips_dir(%opt);
}

1;
