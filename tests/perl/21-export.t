use strict;
use warnings;
use utf8;
use Test::More;
use lib 't/lib';

# Export: a synthetic side -> take.flac, analysis -> tracks, export into FLACs with tags,
# a bit-identical cut (the decoded samples of a track = the same range of the take).

use Encode ();
use File::Temp ();
use Plugins::AudioIn::Analyze;
use Plugins::AudioIn::Export;
use Plugins::AudioIn::Jobs;
use Plugins::AudioIn::Peaks;
use Plugins::AudioIn::Tools;
use SynthRecord;

my $flac = Plugins::AudioIn::Tools::find('flac');
my $meta = Plugins::AudioIn::Tools::find('metaflac');
plan skip_all => 'no flac/metaflac' unless $flac && $meta;

my $dir = File::Temp::tempdir(CLEANUP => 1);
my $rec = SynthRecord::make(rate => 8000);
my $rate = $rec->{rate};
my $take = "$dir/A-1.flac";
{
	open(my $fh, '|-', $flac, '--silent', '-0', '--force-raw-format', '--endian=little', '--sign=signed', '--channels=2',
		'--bps=24', "--sample-rate=$rate", '-o', $take, '-') or die;
	binmode $fh;
	print $fh $rec->{pcm};
	close $fh or die "flac: $?";
}
my $p = Plugins::AudioIn::Peaks->new(rate => $rate);
my $an = Plugins::AudioIn::Analyze::analyze(peaks => Plugins::AudioIn::Peaks::parse($p->add($rec->{pcm}) . $p->flush), rate => $rate);
is(scalar @{ $an->{tracks} }, 4, 'analysis: 4 tracks');

my @titles = ('First', 'Second: part/2', 'Third é', "Fourth \x{fc}\x{2026} it\x{2019}s");    # the last one: characters above latin-1
my @tracks = map { { start => $an->{tracks}[$_]{start}, end => $an->{tracks}[$_]{end}, title => $titles[$_], keep => 1 } } 0 .. 3;
$tracks[2]{keep} = 0;    # the third is not saved
my $s = {
	id => '20261119-120000', type => 'vinyl', meta => { artist => 'Test Dvořák', album => 'Album Č', year => '1979' },
	parts => [ { name => 'A', takes => [ { name => 'A-1', file => 'A-1.flac', ok => 1, rate => $rate, frames => $rec->{frames},
		tracks => \@tracks } ] }, { name => 'B', takes => [] } ],
};

# the root as a character string (as it comes from the prefs): the file names must still be encoded only once
my $root = "$dir/out";
utf8::upgrade($root);
my ($plan, $err) = Plugins::AudioIn::Export::plan(session => $s, take_path => sub { $take }, root => $root, res_tag => 1);
ok($plan, 'plan') or diag $err;
is($plan->{dir}, "$dir/out/Test Dvořák/Album Č (1979) [24-8]", 'album folder with the year and resolution');
is(scalar @{ $plan->{tracks} }, 3, 'only checked tracks are exported');
is($plan->{tracks}[1]{file}, '02 - Second- part-2.flac', 'a file name safe for Windows');
my %tags = map { @$_ } @{ $plan->{tracks}[2]{tags} };
is($tags{TRACKNUMBER}, 3, 'numbering skips the one not saved');
is($tags{VINYLTRACK}, 'A4', 'the position on the side stays A4');
is($tags{MEDIA}, '12" Vinyl', 'MEDIA');

my ($none) = Plugins::AudioIn::Export::plan(session => { parts => [] }, take_path => sub { $take }, root => $dir);
ok(!$none, 'no tracks, no plan');

my $ex = Plugins::AudioIn::Export->new(spawn => sub { Plugins::AudioIn::Jobs->spawn(@_) });
my ($ok) = $ex->start(plan => $plan, session => $s->{id}, root => $root, flac => $flac, level => 0);
ok($ok, 'export started');
my ($ok2, $e2) = $ex->start(plan => $plan, session => $s->{id}, root => "$dir/out");
is($e2->{error}, 'export_busy', 'a second export while one runs: busy');
Plugins::AudioIn::Jobs::run_loop_for_tests(60);
my $last = $ex->snapshot;
ok($last->{ok}, 'export succeeded') or diag explain $last;
is($last->{total}, 3, '3 tracks');
my $out = $plan->{dir};
ok(-f "$out/01 - First.flac", 'first track');
ok(-f "$out/audioin.log", 'export log');
my $uni = Encode::encode('UTF-8', "$out/$plan->{tracks}[2]{file}");
ok(-f $uni, 'a title above latin-1: the file name is UTF-8, encoded once') or diag explain [ glob("$dir/out/*/*/03*") ];
ok(!-d "$dir/out/.export-tmp/$s->{id}", 'temporary folder removed');

for my $i (0, 1) {
	my $t = $plan->{tracks}[$i];
	my $f = "$out/$t->{file}";
	my $n = `'$meta' --show-total-samples '$f'`;
	chomp $n;
	is($n, $t->{until} - $t->{skip}, "track " . ($i + 1) . ": number of samples = boundaries");
	my $pcm = `'$flac' -dcs --force-raw-format --endian=little --sign=signed '$f'`;
	ok($pcm eq substr($rec->{pcm}, $t->{skip} * 6, ($t->{until} - $t->{skip}) * 6), "track " . ($i + 1) . ": bit-identical to the take");
}
my $title = `'$meta' --show-tag=TITLE '$out/02 - Second- part-2.flac'`;
like($title, qr/TITLE=Second: part\/2/, 'tag TITLE with the original characters');

# a second export of the same session does not overwrite the first
($ok) = $ex->start(plan => $plan, session => $s->{id}, root => "$dir/out", flac => $flac, level => 0);
Plugins::AudioIn::Jobs::run_loop_for_tests(60);
is($ex->snapshot->{dir}, "$plan->{dir} (2)", 'a repeated export goes into " (2)"');
ok(!defined $ex->snapshot->{replay_gain}, 'ReplayGain off: nothing done');
my $g0 = `'$meta' --show-tag=REPLAYGAIN_ALBUM_GAIN '$out/01 - First.flac'`;
is($g0, '', 'ReplayGain off: no tags');

# ReplayGain on: computed over the whole new set, before the folder appears
($ok) = $ex->start(plan => $plan, session => $s->{id}, root => "$dir/out", flac => $flac, level => 0,
	replay_gain => 1, metaflac => $meta);
Plugins::AudioIn::Jobs::run_loop_for_tests(60);
my $rg = $ex->snapshot;
ok($rg->{ok}, 'export with ReplayGain succeeded') or diag explain $rg;
is($rg->{replay_gain}, 1, 'ReplayGain reported as added');
like($rg->{replay_gain_note}, qr/^-?[\d.]+ dB\z/, 'the album gain is reported for the page');
is($rg->{dir}, "$plan->{dir} (3)", 'into " (3)"');
my %album;
for my $t (@{ $plan->{tracks} }) {
	my $f = Encode::encode('UTF-8', "$rg->{dir}/$t->{file}");
	my $tags = `'$meta' --show-tag=REPLAYGAIN_TRACK_GAIN --show-tag=REPLAYGAIN_ALBUM_GAIN '$f'`;
	like($tags, qr/REPLAYGAIN_TRACK_GAIN=\S+ dB/, "track $t->{n}: track gain");
	$album{$1} = 1 if $tags =~ /REPLAYGAIN_ALBUM_GAIN=(\S+ dB)/;
}
is(scalar keys %album, 1, 'one album gain shared by all tracks');
like(do { local (@ARGV, $/) = ("$rg->{dir}/audioin.log"); <> }, qr/ReplayGain added, album gain \S+ dB/, 'noted in the album log');

# mixed sample rates: album gain skipped, the export still succeeds
my %mixed = (%$plan, tracks => [ map { { %$_ } } @{ $plan->{tracks} } ]);
$mixed{tracks}[0]{rate} = 48000;
($ok) = $ex->start(plan => \%mixed, session => $s->{id}, root => "$dir/out", flac => $flac, level => 0,
	replay_gain => 1, metaflac => $meta);
Plugins::AudioIn::Jobs::run_loop_for_tests(60);
my $mx = $ex->snapshot;
ok($mx->{ok}, 'mixed rates: export still succeeds');
is($mx->{replay_gain}, 0, 'mixed rates: ReplayGain skipped');
like($mx->{replay_gain_note}, qr/different sample rates/, 'the short reason is reported for the page');
like(do { local (@ARGV, $/) = ("$mx->{dir}/audioin.log"); <> }, qr/ReplayGain skipped: tracks have different sample rates/, 'the reason is in the album log');

# no metaflac: skipped, export succeeds
($ok) = $ex->start(plan => $plan, session => $s->{id}, root => "$dir/out", flac => $flac, level => 0,
	replay_gain => 1, metaflac => undef);
Plugins::AudioIn::Jobs::run_loop_for_tests(60);
ok($ex->snapshot->{ok} && $ex->snapshot->{replay_gain} == 0, 'no metaflac: skipped, export succeeds');

# metaflac fails: skipped, export succeeds
($ok) = $ex->start(plan => $plan, session => $s->{id}, root => "$dir/out", flac => $flac, level => 0,
	replay_gain => 1, metaflac => '/bin/false');
Plugins::AudioIn::Jobs::run_loop_for_tests(60);
ok($ex->snapshot->{ok} && $ex->snapshot->{replay_gain} == 0, 'metaflac error: skipped, export succeeds');

done_testing;
