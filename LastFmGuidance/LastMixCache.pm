package Plugins::LastFmGuidance::LastMixCache;

use strict;
use warnings;
use File::Spec::Functions qw(catfile);
use File::Basename qw(dirname);
use File::Temp ();
use JSON::PP ();
use Time::HiRes ();

# The lookup happens in a native child: SQLite contention never blocks the LMS
# event loop. Missing/unavailable caches are a miss, never an empty result.
sub read_async {
    my ($program, $store_path, $cache_root, $artists, $callback) = @_;
    return $callback->([]) unless -f $store_path && @$artists;
    my $directory = eval { File::Temp::tempdir('lastmix-cache-XXXXXXXX', DIR => $cache_root) };
    return $callback->([]) unless $directory;
    my ($request, $stdout, $stderr) = map { catfile($directory, $_) } qw(request.json stdout.json stderr.txt);
    my $job = eval {
        require Proc::Background;
        require Slim::Utils::Timers;
        open my $fh, '>:raw', $request or die $!;
        print {$fh} JSON::PP::encode_json({store_path => $store_path, artists => $artists}) or die $!;
        close $fh or die $!;
        my $process = Proc::Background->new({die_upon_destroy => 0}, $^X,
            catfile(dirname(__FILE__), 'GraphRunner.pl'), $stdout, $stderr,
            $program, 'graph', 'read-artists', '--request', $request);
        die 'cannot launch Last.fm cache reader' unless $process;
        bless { process => $process, directory => $directory, request => $request,
            stdout => $stdout, stderr => $stderr, callback => $callback, started => Time::HiRes::time() },
            'Plugins::LastFmGuidance::LastMixCache::Job';
    };
    unless ($job) {
        unlink $request, $stdout, $stderr;
        rmdir $directory;
        return $callback->([]);
    }
    $job->_poll();
}

package Plugins::LastFmGuidance::LastMixCache::Job;

sub _poll {
    my ($self) = @_;
    if ($self->{process}->alive) {
        if ($self->{callback} && Time::HiRes::time() - $self->{started} >= 2) {
            my $callback = delete $self->{callback};
            $callback->([]);
        }
        if (!$self->{terminated} && $^O ne 'MSWin32' && Time::HiRes::time() - $self->{started} >= 10) {
            $self->{terminated} = 1;
            kill 'TERM', $self->{process}->pid;
        }
        Slim::Utils::Timers::setTimer($self, Time::HiRes::time() + 0.1, \&_poll);
        return;
    }
    my $data;
    if ($self->{callback} && -s $self->{stdout} && -s $self->{stdout} <= 8_000_000) {
        $data = eval {
            open my $fh, '<:raw', $self->{stdout} or die $!;
            local $/; my $text = <$fh>; close $fh;
            JSON::PP::decode_json($text);
        };
    }
    unlink @{$self}{qw(request stdout stderr)};
    rmdir $self->{directory};
    if (my $callback = delete $self->{callback}) {
        $callback->(ref($data) eq 'HASH' && ($data->{schema_version} || 0) == 1
            && ref($data->{artists}) eq 'ARRAY' ? $data->{artists} : []);
    }
}

package Plugins::LastFmGuidance::LastMixCache;

# LastMix does not expose its HTTP cache lifetime. Its observation time is the
# time it was received locally, not proof of when Last.fm supplied the data.
sub select {
    my ($entry, $settings, $now) = @_;
    return unless ref($entry) eq 'HASH';
    $settings ||= {};
    my $limit = $settings->{artist_result_limit} || 0;
    my $required = $limit && $limit < 25 ? $limit : 25;
    my @choices;
    my $direct = $entry->{direct};
    if (ref($direct) eq 'HASH' && ref($direct->{results}) eq 'ARRAY') {
        my $requested = $direct->{requested_limit} || 0;
        if ($direct->{empty} || !$requested || $requested >= $required
                || ($direct->{actual_result_count} || 0) < $requested) {
            my $days = $direct->{empty} ? $settings->{empty_artist_refresh_days} : $settings->{artist_refresh_days};
            my $at = $direct->{validated_at} || 0;
            my $expiry = $days ? $at + $days * 86400 : ($direct->{source} || '') eq 'lastmix'
                ? $at + ($direct->{empty} ? 7 : 30) * 86400 : ($direct->{expires_at} || 0);
            push @choices, {source => $direct->{source} || 'api_key', at => $at,
                fresh => $expiry > $now ? 1 : 0, empty => $direct->{empty} ? 1 : 0,
                results => $direct->{results}};
        }
    }
    my $mix = $entry->{lastmix};
    if (ref($mix) eq 'HASH' && ref($mix->{results}) eq 'ARRAY'
            && (@{$mix->{results}} || defined($mix->{empty}))
            && ($mix->{requested_limit} || 0) >= $required) {
        my $at = int(($mix->{observed_at_ms} || 0) / 1000);
        my $days = $mix->{empty} ? ($settings->{empty_artist_refresh_days} || 7) : ($settings->{artist_refresh_days} || 30);
        push @choices, {source => 'lastmix', at => $at, fresh => $at + $days * 86400 > $now ? 1 : 0,
            empty => $mix->{empty} ? 1 : 0, results => $mix->{results}};
    }
    return unless @choices;
    @choices = sort { $b->{fresh} <=> $a->{fresh} || $b->{at} <=> $a->{at} } @choices;
    my $chosen = $choices[0];
    my @results = @{$chosen->{results}};
    splice(@results, $limit) if $limit && @results > $limit;
    return {%$chosen, results => \@results};
}

1;
