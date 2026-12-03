use strict;
use warnings;
use utf8;
use Test::More;

# Move to library with a choice of destination: browsing the library folders, a new folder, destination.

use File::Temp ();
use Plugins::AudioIn::Library;
use Plugins::AudioIn::Naming;

my $root = File::Temp::tempdir(CLEANUP => 1);
my $fs = \&Plugins::AudioIn::Naming::fs_bytes;
my $mk = sub { my $p = $fs->($_[0]); my @parts = split m{/}, $p; my $acc = ''; for (@parts) { next unless length; $acc .= "/$_"; mkdir $acc } };
my ($cd, $sacd) = ("$root/Music/CD", "$root/Music/SACD");
$mk->("$cd/$_") for ('Enigma', 'enya', 'Đorđe Balašević', 'AC-DC', '.hidden');
$mk->("$sacd/Pink Floyd");
open(my $f, '>', $fs->("$cd/notes.txt")) or die; close $f;
my @media = ($cd, $sacd);

# roots
my ($b, $e) = Plugins::AudioIn::Library::browse('', \@media);
is_deeply([ map { $_->{path} } @{ $b->{dirs} } ], \@media, 'no path: music folders');
ok(!defined $b->{parent}, 'the root has no parent');

($b) = Plugins::AudioIn::Library::browse($cd, \@media);
is_deeply([ map { $_->{name} } @{ $b->{dirs} } ], [ 'AC-DC', 'Enigma', 'enya', 'Đorđe Balašević' ], 'artists: sorted case-insensitively, without hidden ones and files');
ok(!defined $b->{parent}, 'music folder: no parent (does not go above the library)');
($b) = Plugins::AudioIn::Library::browse("$cd/Enigma", \@media);
is($b->{parent}, $cd, 'parent of the artist');
is_deeply($b->{dirs}, [], 'empty artist folder');

(undef, $e) = Plugins::AudioIn::Library::browse("$root/Music", \@media);
is($e, 'outside_library', 'above the music folder: refused');
(undef, $e) = Plugins::AudioIn::Library::browse("$cd/../..", \@media);
is($e, 'outside_library', '.. refused');
(undef, $e) = Plugins::AudioIn::Library::browse("$cd/Missing", \@media);
is($e, 'not_found', 'missing folder');
($b) = Plugins::AudioIn::Library::browse($cd, \@media, limit => 2);
ok($b->{truncated} && @{ $b->{dirs} } == 2, 'limit on the number of folders');

# nov folder
my ($nd, $ne) = Plugins::AudioIn::Library::make_dir($cd, 'Bob Marley: Live?', \@media);
is($nd, "$cd/Bob Marley- Live", 'new folder: a safe name');
ok(-d $fs->($nd), 'new folder created');
($nd) = Plugins::AudioIn::Library::make_dir($cd, 'Enigma', \@media);
is($nd, "$cd/Enigma", 'existing folder: returned');
(undef, $ne) = Plugins::AudioIn::Library::make_dir($cd, 'notes.txt', \@media);
is($ne, 'exists', 'a file name: exists');
(undef, $ne) = Plugins::AudioIn::Library::make_dir($cd, '  ', \@media);
is($ne, 'bad_name', 'empty name');
(undef, $ne) = Plugins::AudioIn::Library::make_dir("$root/x", 'A', \@media);
is($ne, 'outside_library', 'outside the library');

# move destination
my $rips = "$root/CD-Rips";
$mk->("$rips/Enigma/The Cross of Changes");
my ($dest, $err) = Plugins::AudioIn::Library::plan_move_to("$rips/Enigma/The Cross of Changes", "$cd/Enigma", undef, $rips, \@media);
is($dest, "$cd/Enigma/The Cross of Changes", 'default name = name of the rip folder');
($dest) = Plugins::AudioIn::Library::plan_move_to("$rips/Enigma/The Cross of Changes", "$cd/Enigma", 'Enigma - The Cross of Changes (1993)', $rips, \@media);
is($dest, "$cd/Enigma/Enigma - The Cross of Changes (1993)", 'given name');
$mk->("$cd/Enigma/Taken");
(undef, $err) = Plugins::AudioIn::Library::plan_move_to("$rips/Enigma/The Cross of Changes", "$cd/Enigma", 'Taken', $rips, \@media);
is($err, 'exists', 'exists: never overwritten');
(undef, $err) = Plugins::AudioIn::Library::plan_move_to("$rips/Enigma/The Cross of Changes", "$root/Music", undef, $rips, \@media);
is($err, 'outside_library', 'destination outside the library');
(undef, $err) = Plugins::AudioIn::Library::plan_move_to("$root/x/y", "$cd/Enigma", undef, $rips, \@media);
is($err, 'outside_rips', 'source outside the rip folder');
# a read-only destination (for example a network share mounted ro): not_writable before copying
$mk->("$cd/RO");
chmod 0555, $fs->("$cd/RO");
SKIP: {
	skip 'folder 0555 is still writable (root or an FS without permissions)', 1 if -w $fs->("$cd/RO");
	(undef, $err) = Plugins::AudioIn::Library::plan_move_to("$rips/Enigma/The Cross of Changes", "$cd/RO", undef, $rips, \@media);
	is($err, 'not_writable', 'read-only destination: not_writable');
}
chmod 0755, $fs->("$cd/RO");

# another disk (EXDEV): cp -R into .part (no -a/-p: exFAT/NTFS/SMB do not allow chown), then rename
{
	require POSIX;
	$mk->("$rips/X/Album");
	open(my $af, '>', $fs->("$rips/X/Album/01.flac")) or die; print {$af} 'flac'; close $af;
	my (@argv, @res);
	Plugins::AudioIn::Library::move_async("$rips/X/Album", "$cd/X/Album",
		rename  => sub { $! = POSIX::EXDEV(); 0 },
		spawn   => sub { my ($a, $c) = @_; push @argv, [@$a]; $c->(system(@$a) >> 8) },
		on_done => sub { @res = @_ });
	is_deeply([ @{ $argv[0] }[0 .. 2] ], [ 'cp', '-R', '--' ], 'EXDEV: cp -R');
	ok(!(grep { /^-(?:a|p)\z|^--preserve/ } @{ $argv[0] }), 'EXDEV: owner and permissions are not carried over');
	ok($res[0], 'EXDEV: moved') or diag $res[1];
	ok(-f $fs->("$cd/X/Album/01.flac") && !-d $fs->("$rips/X/Album"), 'EXDEV: copy at the destination, source deleted');
}

# the whole move (same FS)
my ($ok, $merr) = Plugins::AudioIn::Library::move("$rips/Enigma/The Cross of Changes", "$cd/Enigma/The Cross of Changes", rips_root => $rips);
ok($ok, 'moved') or diag $merr;
ok(-d $fs->("$cd/Enigma/The Cross of Changes"), 'at the destination');
ok(!-d $fs->("$rips/Enigma"), 'an empty artist folder in the rip folder removed');

# deleting an exported album (to free space): only inside the rips root, never hidden folders or the root
$mk->("$rips/Vangelis/Albedo 0.39 (1976)");
$mk->("$rips/Vangelis/Heaven and Hell (1975)");
$mk->("$rips/.sessions/20261203-104044");
my ($dok, $derr) = Plugins::AudioIn::Library::delete_rip("$rips/Vangelis/Albedo 0.39 (1976)", $rips);
ok($dok && !-d $fs->("$rips/Vangelis/Albedo 0.39 (1976)"), 'delete: the album folder is gone') or diag $derr;
ok(-d $fs->("$rips/Vangelis"), 'delete: the artist folder stays while it has another album');
($dok) = Plugins::AudioIn::Library::delete_rip("$rips/Vangelis/Heaven and Hell (1975)", $rips);
ok($dok && !-d $fs->("$rips/Vangelis"), 'delete: the last album takes the empty artist folder with it');
(undef, $derr) = Plugins::AudioIn::Library::delete_rip("$rips/.sessions/20261203-104044", $rips);
is($derr, 'outside_rips', 'delete: never a hidden folder (the recordings)');
ok(-d $fs->("$rips/.sessions/20261203-104044"), 'delete: the recordings are still there');
(undef, $derr) = Plugins::AudioIn::Library::delete_rip($rips, $rips);
is($derr, 'outside_rips', 'delete: never the rips root');
(undef, $derr) = Plugins::AudioIn::Library::delete_rip("$rips/../CD", $rips);
is($derr, 'outside_rips', 'delete: no ..');
(undef, $derr) = Plugins::AudioIn::Library::delete_rip("$cd/Enigma/Taken", $rips);
is($derr, 'outside_rips', 'delete: never in the library');
ok(-d $fs->("$cd/Enigma/Taken"), 'delete: the library folder is untouched');
(undef, $derr) = Plugins::AudioIn::Library::delete_rip("$rips/Nobody/Nothing", $rips);
is($derr, 'not_found', 'delete: a missing folder');
done_testing;
