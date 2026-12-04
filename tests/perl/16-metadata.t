use strict;
use warnings;
use utf8;
use Test::More;

use Plugins::AudioIn::Metadata;

sub fx { my ($f) = @_; open(my $fh, '<:raw', "t/fixtures/mb/$f") or die "$f: $!"; local $/; return <$fh> }

# URLs
my $u = Plugins::AudioIn::Metadata::search_url('Pink Floyd', 'The Dark Side of the Moon');
like($u, qr{^https://musicbrainz\.org/ws/2/release\?query=artist%3A%22Pink%20Floyd%22%20AND%20release%3A%22The%20Dark%20Side%20of%20the%20Moon%22&fmt=json&limit=25\z}, 'search url');
like(Plugins::AudioIn::Metadata::search_url('AC/DC', 'Đorđe: "X"'), qr/AC%5C%2FDC.*%C4%90or%C4%91e%5C%3A%20%5C%22X%5C%22/, 'Lucene escape + UTF-8');
ok(!defined Plugins::AudioIn::Metadata::search_url('', ''), 'empty search');
sub _unesc { my ($u) = @_; $u =~ s/%([0-9A-Fa-f]{2})/chr hex $1/ge; return $u }
{
	my $f = _unesc(Plugins::AudioIn::Metadata::search_url('Bryan Ferry', 'Avalon', fuzzy => 1));
	like($f, qr/artist:\(\+bryan~1 \+ferry~1\)/i, 'fuzzy: every artist word required, one letter off for short words');
	like($f, qr/release:\(\+avalon~1\)/i, 'fuzzy: "avalon" may not turn into "analog" (two letters off)');
	like(_unesc(Plugins::AudioIn::Metadata::search_url(undef, 'Wonderful', fuzzy => 1)), qr/\+wonderful~2/i, 'long words: two letters off');
}
{
	like(_unesc(Plugins::AudioIn::Metadata::search_url(undef, 'Avalon', artists => ['Roxy Music', 'The Explorers'])),
		qr/artist:\("Roxy Music" OR "The Explorers"\) AND release:"Avalon"/, 'search within the groups of an artist');
	my $rels = { relations => [
		{ type => 'member of band', direction => 'forward', artist => { name => 'Roxy Music' } },
		{ type => 'member of band', direction => 'backward', artist => { name => 'Someone' } },
		{ type => 'collaboration', direction => 'forward', artist => { name => 'Other' } },
		{ type => 'member of band', direction => 'forward', artist => { name => 'Roxy Music' } } ] };
	is_deeply(Plugins::AudioIn::Metadata::bands($rels), ['Roxy Music'], 'bands: only groups the artist was a member of, once');
	ok(!Plugins::AudioIn::Metadata::artist_rels_url({ artists => [ { id => '4aae17a7-9f0c-487b-b60e-f8eafb410b1d', score => 60 } ] }), 'a weak artist match is not used');
	like(Plugins::AudioIn::Metadata::artist_rels_url({ artists => [ { id => '4aae17a7-9f0c-487b-b60e-f8eafb410b1d', score => 100 } ] }), qr/artist-rels/, 'a sure match: its relations');
}
ok(!defined Plugins::AudioIn::Metadata::release_url('../x'), 'bad id');

# search
my $s = Plugins::AudioIn::Metadata::parse_search(fx('search-dsotm.json'), 'vinyl');
ok(@$s >= 1, 'search results');
is($s->[0]{artist}, 'Pink Floyd', 'artist');
like($s->[0]{formats}, qr/Vinyl/, 'format');
ok($s->[0]{match}, 'vinyl fits the source type');

# a release with sides A/B
my $r = Plugins::AudioIn::Metadata::parse_release(fx('release-dsotm2.json'));
is($r->{album}, 'The Dark Side of the Moon', 'album');
is($r->{year}, 2015, 'release year (reissue)');
is($r->{original_year}, 1973, 'original year');
ok($r->{has_cover}, 'has a cover');
my $sides = Plugins::AudioIn::Metadata::sides($r);
is_deeply([ map { $_->{name} } @$sides ], [qw(A B)], 'sides A and B');
is(scalar @{ $sides->[0]{tracks} }, 5, 'side A: 5 tracks');
ok($sides->[0]{tracks}[0]{length} > 30, 'duration in seconds');
ok($sides->[0]{tracks}[0]{recording_id}, 'recording id');
my $a = Plugins::AudioIn::Metadata::assign($r, [ { name => 'A' }, { name => 'B' } ]);
is($a->{B}[0]{number}, 'B1', 'part B gets side B');

# double LP: sides A-D on two media
$r = Plugins::AudioIn::Metadata::parse_release(fx('release-wall.json'));
$sides = Plugins::AudioIn::Metadata::sides($r);
is_deeply([ map { $_->{name} } @$sides ], [qw(A B C D)], 'double LP: A-D');
$a = Plugins::AudioIn::Metadata::assign($r, [ map { { name => $_ } } qw(A B C D) ]);
is(scalar @{ $a->{D} }, 7, 'side D: 7 tracks');

# a release without side labels (1..10): split by the music duration in the take
$r = Plugins::AudioIn::Metadata::parse_release(fx('release-dsotm.json'));
$sides = Plugins::AudioIn::Metadata::sides($r);
ok(!defined $sides->[0]{name}, 'no side labels');
my @len = map { $_->{length} } @{ $sides->[0]{tracks} };
my $sideA = 0;
$sideA += $len[$_] for 0 .. 4;
$a = Plugins::AudioIn::Metadata::assign($r, [ { name => 'A', seconds => $sideA + 3 }, { name => 'B', seconds => 1000 } ]);
is(scalar @{ $a->{A} }, 5, 'side A: the first 5 by duration');
is(scalar @{ $a->{B} }, 5, 'side B: the rest');
done_testing;
