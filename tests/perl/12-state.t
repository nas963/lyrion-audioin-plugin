use strict;
use warnings;
use Test::More;

use File::Temp ();
use Plugins::AudioIn::Sessions;
use Plugins::AudioIn::State;

my $root = File::Temp::tempdir(CLEANUP => 1);
my $ses = Plugins::AudioIn::Sessions->new(root => sub { $root });

# ---------- Sessions ----------
my ($s, $err) = $ses->create(type => 'vinyl', artist => 'Miles Davis', album => 'Kind of Blue', now => 1700000000);
ok($s, 'session created') or diag $err;
like($s->{id}, qr/^\d{8}-\d{6}\z/, 'session id');
is_deeply([ map { $_->{name} } @{ $s->{parts} } ], [qw(A B)], 'record: sides A and B');
my ($s2) = $ses->create(type => 'radio', now => 1700000000);
is($s2->{id}, "$s->{id}-2", 'same second: suffix -2');
is_deeply([ map { $_->{name} } @{ $s2->{parts} } ], [qw(1 2)], 'radio: parts 1 and 2');
is(scalar @{ $ses->list }, 2, 'session list');
is($ses->get('../etc'), undef, 'a bad id is refused');

my $p = $ses->next_part($s, 'B');
is($p->{name}, 'C', 'C comes after B');
ok(!$ses->ensure_part($s, 'A/B'), 'an invalid part name');
my ($path, $name) = $ses->new_take_path($s, $ses->part($s, 'A'));
is($name, 'A-1', 'the first take of side A');
open(my $fh, '>', $path) or die; close $fh;
(undef, $name) = $ses->new_take_path($s, $ses->part($s, 'A'));
is($name, 'A-2', 'the second take of side A');

# ---------- State ----------
my (@sent, $now, %player);
$now = 1000;
my %prefs = (source => 'file', testFile => '/x.flac', preroll => 5, flacLevel => 5, reaction => 0.5, idleClose => 10,
	sourceType => 'vinyl');
my $st = Plugins::AudioIn::State->new(
	send => sub { push @sent, $_[0]; 1 }, pref => sub { $prefs{ $_[0] } }, sessions => $ses, now => sub { $now },
	player_pos => sub { @{ $player{ $_[0] } || [] } },
);

my ($ok, $e) = $st->open_input;
is($e->{error}, 'helper', 'no helper, no opening');
$st->on_event({ ev => 'ready' });
($ok) = $st->open_input;
ok($ok, 'open sent');
is($sent[-1]{src}, 'file', 'command: file source');
$st->on_event({ ev => 'opened', rate => 48000, src => 'file', epoch => 1, head => 0 });
ok($st->snapshot->{input}{open}, 'input open');

# listening: a reader that shows up after Listen belongs to the player
$st->listen_started('aa:bb');
$st->on_event({ ev => 'client', n => 1, start => 480000, epoch => 1 });
$player{'aa:bb'} = [ 'audioin://live?delay=3', 2.5 ];
is($st->player_frame('aa:bb'), 480000 + 120000, 'player position = start + played');

# recording without a session creates a new one
@sent = ();
($ok, $e) = $st->rec_start;
ok($ok, 'recording started') or diag explain $e;
is($sent[0]{cmd}, 'rec_start', 'command rec_start');
like($sent[0]{path}, qr{/\.sessions/\d{8}-\d{6}(-\d+)?/A-1\.flac\z}, 'take path');
is($sent[0]{preroll}, 5, 'pre-recording from the settings');
my $sid = $st->snapshot->{session}{id};
($ok, $e) = $st->rec_start;
is($e->{error}, 'recording', 'a second recording is not allowed');

$st->on_event({ ev => 'rec', state => 'rec', id => $sent[0]{id}, preroll => 5 });
($ok, undef, my $how) = $st->marker(player => 'aa:bb');
is($how, 'player', 'marker by the player');
is($sent[-1]{pos}, 600000, 'marker: player position');
($ok, undef, $how) = $st->marker(player => 'cc:dd');
is($how, 'reaction', 'marker without a player: reaction');
is($sent[-1]{back}, 0.5, 'marker: 0.5 s back');

# the end of the take writes it into the session
$st->on_event({ ev => 'rec', state => 'stopped', id => $sent[0]{id}, ok => 1, frames => 96000 });
ok(!$st->snapshot->{rec}, 'recording finished');
my $sess = $ses->get($sid);
is(scalar @{ $ses->part($sess, 'A')->{takes} }, 1, 'take written into side A');

($ok, undef, my $next) = $st->next_part;
is($next, 'B', 'the next side is B');

# inactivity closes the input
$st->on_event({ ev => 'client', n => 0 });
@sent = ();
$now += 11 * 60;
ok($st->idle_check, 'after 10 min of inactivity the input closes');
is($sent[0]{cmd}, 'close', 'command close');

# the helper dies in the middle of a recording
$st->on_event({ ev => 'opened', rate => 48000, epoch => 2 });
$st->rec_start;
$st->on_event({ ev => 'helper', state => 'down' });
ok(!$st->snapshot->{rec}, 'recording marked as interrupted');
ok(!$st->snapshot->{input}{open}, 'input closed when the helper dies');

# ---------- deleting ----------
{
	my ($d) = $ses->create(type => 'cassette', now => 1700000100);
	my $dir = $ses->dir . "/$d->{id}";
	for my $f (qw(A-1.flac A-1.json A-1.peaks A-10.flac)) { open(my $fh, '>', "$dir/$f") or die; close $fh }
	$ses->add_take($d, 'A', name => 'A-1', ok => 1);
	$ses->add_take($d, 'A', name => 'A-10', ok => 1);
	ok($ses->delete_take($d, 'A-1'), 'take deleted');
	ok(!-e "$dir/A-1.flac" && !-e "$dir/A-1.json" && !-e "$dir/A-1.peaks", 'its files are gone');
	ok(-e "$dir/A-10.flac", 'A-10 is not touched');
	is_deeply([ map { $_->{name} } @{ $ses->get($d->{id})->{parts}[0]{takes} } ], ['A-10'], 'only A-10 left');
	ok(!$ses->delete_take($d, 'A-1'), 'a missing take: 0');
	ok(!$ses->delete_take($d, '../x'), 'a bad name is refused');
	ok($ses->delete_session($d->{id}), 'album deleted');
	ok(!-d $dir, 'its folder is gone');
	ok(!$ses->delete_session('../etc'), 'a bad id is refused');
}

done_testing;
