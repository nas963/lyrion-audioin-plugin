use strict;
use warnings;
use Test::More;
use lib 't/lib';

use File::Temp ();
use Plugins::AudioIn::Editor;
use Plugins::AudioIn::Peaks;
use Plugins::AudioIn::Sessions;
use SynthRecord;

my $root = File::Temp::tempdir(CLEANUP => 1);
my $ses = Plugins::AudioIn::Sessions->new(root => sub { $root });
my ($s) = $ses->create(type => 'vinyl');
my $rec = SynthRecord::make(rate => 8000);
my $dir = $ses->dir . "/$s->{id}";
my $p = Plugins::AudioIn::Peaks->new(rate => 8000);
open(my $fh, '>:raw', "$dir/A-1.peaks") or die; print $fh $p->add($rec->{pcm}) . $p->flush; close $fh;
open($fh, '>', "$dir/A-1.flac") or die; close $fh;
open($fh, '>', "$dir/A-1.json") or die; print $fh qq({"frames":$rec->{frames},"rate":8000,"markers":[]}); close $fh;
$ses->add_take($s, 'A', name => 'A-1', ok => 1);

my $ed = Plugins::AudioIn::Editor->new(sessions => $ses);
my ($ok, $err, $tracks) = $ed->analyze($s->{id}, 'A-1');
ok($ok, 'analysis') or diag explain $err;
is(scalar @$tracks, 4, '4 tracks');
ok((grep { $_->{keep} } @$tracks) == 4, 'all checked');

# titles and checkmarks stay after a new analysis
$tracks->[0]{title} = 'First';
$tracks->[2]{keep} = 0;
($ok) = $ed->set_tracks($s->{id}, 'A-1', $tracks);
ok($ok, 'edits saved');
($ok, $err, $tracks) = $ed->analyze($s->{id}, 'A-1');
is($tracks->[0]{title}, 'First', 'the title stays after the analysis');
is($tracks->[2]{keep}, 0, 'the checkmark stays after the analysis');

($ok, $err) = $ed->set_tracks($s->{id}, 'A-1', [ { start => 100, end => 50 } ]);
is($err->{error}, 'bad_tracks', 'end before start');
($ok, $err) = $ed->set_tracks($s->{id}, 'A-1', [ { start => 0, end => 9e9 } ]);
is($err->{error}, 'bad_tracks', 'outside the take');
($ok, $err) = $ed->set_tracks($s->{id}, 'A-1', [ { start => 0, end => 100 }, { start => 50, end => 200 } ]);
is($err->{error}, 'bad_tracks', 'overlap');
($ok, $err) = $ed->set_tracks($s->{id}, 'X-9', [ { start => 0, end => 100 } ]);
is($err->{error}, 'no_take', 'a missing take');

my ($ov) = $ed->overview($s->{id}, 'A-1', 500);
ok(@{ $ov->{points} } >= 500 && @{ $ov->{points} } <= 502, 'overview: ~500 points');
ok((grep { $_->[0] > 0.2 } @{ $ov->{points} }), 'overview: there is music');
is($ov->{part}, 'A', 'overview: side');

# A MusicBrainz release: metadata, sides, titles and IDs on the side A take
use Plugins::AudioIn::Metadata;
my $rel = Plugins::AudioIn::Metadata::parse_release(do { local (@ARGV, $/) = 't/fixtures/mb/release-dsotm2.json'; <> });
($ok, $err, my $res) = $ed->apply_release($s->{id}, $rel);
ok($ok, 'release applied') or diag explain $err;
is_deeply($res->{parts}, { A => 5, B => 5 }, 'sides A and B with 5 tracks each');
is_deeply($res->{analyzed}, ['A-1'], 'the side A take analyzed again');
my $s2 = $ses->get($s->{id});
is($s2->{meta}{album}, 'The Dark Side of the Moon', 'album');
is($s2->{meta}{year}, 1973, 'original year');
is($s2->{meta}{mb_MUSICBRAINZ_ALBUMID}, $rel->{id}, 'MB album id');
my $tk = $s2->{parts}[0]{takes}[0];
# the synthetic take (about as long as "Speak to Me") is far shorter than side A: a partial recording
is(scalar @{ $tk->{tracks} }, 1, 'a short take holds only the tracks that start inside it');
ok($tk->{tracks}[0]{end} <= $rec->{frames}, 'no track past the end of the take');
is($tk->{tracks}[0]{title}, $rel->{media}[0]{tracks}[0]{title}, 'title from the release');
like($tk->{tracks}[0]{mbid} // '', qr/^[0-9a-f-]{36}\z/, 'recording id');
ok($s2->{parts}[1]{mb_tracks}, 'side B waits for a take with the tracks ready');
($ok) = $ed->set_tracks($s->{id}, 'A-1', $tk->{tracks});
is($ses->get($s->{id})->{parts}[0]{takes}[0]{tracks}[0]{mbid}, $tk->{tracks}[0]{mbid}, 'mbid stays after saving the edits');
done_testing;
