use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use File::Spec;
use JSON::PP qw(decode_json encode_json);
use Digest::SHA qw(sha256_hex);
use URI;

# Only LMS infrastructure and HTTP are mocked. The LastMix module itself
# must come from the upstream checkout selected by the workflow.
BEGIN {
    die "Set LASTMIX_LIB to the directory containing Plugins/LastMix/LFM.pm\n"
        unless $ENV{LASTMIX_LIB} && -f "$ENV{LASTMIX_LIB}/Plugins/LastMix/LFM.pm";
    unshift @INC, $ENV{LASTMIX_LIB};

    # LMS defines these compile-time logging constants in the main package.
    package main;
    use constant INFOLOG => 0;
    use constant DEBUGLOG => 0;

    package TestPrefs;
    sub new { bless {}, shift }
    sub init { my ($self, $defaults) = @_; $self->{$_} //= $defaults->{$_} for keys %$defaults }
    sub get { $_[0]->{$_[1]} }
    sub set { $_[0]->{$_[1]} = $_[2] }

    package Slim::Utils::Prefs;
    use Exporter 'import';
    our @EXPORT = qw(preferences);
    our %PREFS;
    sub preferences { $PREFS{$_[0]} ||= TestPrefs->new }
    $INC{'Slim/Utils/Prefs.pm'} = __FILE__;

    package Slim::Utils::Cache;
    our %CACHE;
    sub new { bless {}, shift }
    sub get { $CACHE{$_[1]} }
    sub set { $CACHE{$_[1]} = $_[2] }
    $INC{'Slim/Utils/Cache.pm'} = __FILE__;

    package TestLog;
    sub is_info { 0 }
    sub is_debug { 0 }
    sub info {}
    sub debug {}
    sub warn {}
    sub error {}

    package Slim::Utils::Log;
    use Exporter 'import';
    our @EXPORT = qw(logger);
    sub logger { bless {}, 'TestLog' }
    sub addLogCategory { logger() }
    $INC{'Slim/Utils/Log.pm'} = __FILE__;

    package Slim::Utils::Strings;
    use Exporter 'import';
    our @EXPORT_OK = qw(string);
    sub string { $_[0] }
    $INC{'Slim/Utils/Strings.pm'} = __FILE__;

    package Slim::Utils::PluginManager;
    our @ENABLED = ('Plugins::LastMix::Plugin');
    sub enabledPlugins { @ENABLED }
    $INC{'Slim/Utils/PluginManager.pm'} = __FILE__;

    # LMS supplies the plugin metadata; never retrieve actual credentials.
    package Plugins::LastMix::Plugin;
    sub _pluginDataFor { 'fixture-secret' }

    package TestResponse;
    sub code { $_[0]->{code} }
    sub content { $_[0]->{content} }
    sub message { 'fixture response' }

    package Slim::Networking::SimpleAsyncHTTP;
    our (@PENDING, @REQUESTS, @FIXTURES);
    sub new { my ($class, $ok, $err, $params) = @_; bless { ok => $ok, err => $err }, $class }
    sub get {
        my ($self, $url) = @_;
        my %query = URI->new($url)->query_form;
        push @REQUESTS, \%query;
        die "Unexpected HTTP request" unless @FIXTURES;
        my $fixture = shift @FIXTURES;
        my $response = bless {
            code => $fixture->{code} || 200,
            content => JSON::PP::encode_json($fixture->{body}),
        }, 'TestResponse';
        push @PENDING, sub { ($response->code >= 400 ? $self->{err} : $self->{ok})->($response) };
    }
    sub post { die 'Unexpected POST in similarity lookup' }
    $INC{'Slim/Networking/SimpleAsyncHTTP.pm'} = __FILE__;
}

require Plugins::LastMix::LFM;
require './LastFmGuidance/Provider.pm';
my $lfm = 'Plugins::LastMix::LFM';
my $provider = 'Plugins::LastFmGuidance::Provider';
ok($lfm->can('getSimilarTracks'), 'upstream track method exists');
ok($lfm->can('getSimilarArtists'), 'upstream artist method exists');
is(Plugins::LastFmGuidance::Provider::_lastmix_api_error(), '', 'runtime capability check accepts upstream');
my $prefs = Slim::Utils::Prefs::preferences('plugin.lastmix');
my $guidance = Slim::Utils::Prefs::preferences('plugin.guidancelastfm');
$lfm->aid('fixturebuiltin');
$prefs->set(useCustomApiKey => 0);
$prefs->set(apiKey => 'fixturecustom');

my $track_body = { similartracks => { track => [{
    name => 'Related Song', mbid => 'recording-2', match => '0.9',
    artist => { name => 'Related Artist', mbid => 'artist-2' },
}] } };
my $artist_body = { similarartists => { artist => [{
    name => 'Related Artist', mbid => 'artist-2', match => '0.8',
}] } };

sub reset_http {
    %Slim::Utils::Cache::CACHE = ();
    @Slim::Networking::SimpleAsyncHTTP::REQUESTS = ();
    @Slim::Networking::SimpleAsyncHTTP::PENDING = ();
    @Slim::Networking::SimpleAsyncHTTP::FIXTURES = @_;
}
sub drain_http {
    my $iterations = 0;
    while (@Slim::Networking::SimpleAsyncHTTP::PENDING) {
        die 'Too many callback iterations' if ++$iterations > 20;
        my $next = shift @Slim::Networking::SimpleAsyncHTTP::PENDING;
        $next->();
    }
    is(scalar @Slim::Networking::SimpleAsyncHTTP::FIXTURES, 0, 'all expected HTTP fixtures used');
}
sub requests { \@Slim::Networking::SimpleAsyncHTTP::REQUESTS }

subtest 'MBID lookups and name fallback, asynchronous callback contract' => sub {
    for my $case (
        ['getSimilarTracks', 'track.getSimilar', $track_body, { artist => 'Seed Artist', title => 'Seed Song', mbid => 'recording-1' }],
        ['getSimilarArtists', 'artist.getSimilar', $artist_body, { artist => 'Seed Artist', mbid => 'artist-1' }],
    ) {
        my ($method, $endpoint, $body, $args) = @$case;
        reset_http({ body => $body });
        my @results;
        $lfm->$method(sub { push @results, shift }, $args);
        is(scalar @results, 0, "$method supports pending HTTP");
        drain_http();
        is_deeply(\@results, [$body], "$method delivers response exactly once");
        is(requests()->[0]{method}, $endpoint, 'correct endpoint');
        is(requests()->[0]{mbid}, $args->{mbid}, 'correct MBID');
        is(requests()->[0]{api_key}, 'fixturebuiltin', 'LastMix owns credential selection');
        reset_http({ body => { error => 6, message => 'not found' } }, { body => $body });
        @results = ();
        $lfm->$method(sub { push @results, shift }, $args);
        drain_http();
        is_deeply(\@results, [$body], 'MBID fallback returns name-based response exactly once');
        is(scalar @{requests()}, 2, 'one MBID request followed by one name request');
        is(requests()->[1]{artist}, $args->{artist}, 'name fallback artist');
        ok(!exists requests()->[1]{mbid}, 'name fallback does not reuse MBID');
        is(requests()->[1]{track}, $args->{title}, 'name fallback title') if exists $args->{title};
    }
};

subtest 'LastMix custom credentials and saved-key integration' => sub {
    $prefs->set(useCustomApiKey => 1);
    reset_http({ body => $artist_body });
    my @results;
    $lfm->getSimilarArtists(sub { push @results, shift }, { artist => 'Seed Artist' });
    drain_http();
    is_deeply(\@results, [$artist_body], 'custom-key name lookup works');
    is(requests()->[0]{api_key}, 'fixturecustom', 'LastMix selects configured custom key');
    $guidance->set(source => 'api_key');
    $guidance->set(api_key_source => 'lastmix');
    is_deeply(Plugins::LastFmGuidance::Provider::guidance_provider_process_environment_v1({}, {}),
        { BLISS_GUIDANCE_LASTFM_API_KEY => 'fixturecustom' }, 'provider reads saved LastMix key');
    $prefs->set(useCustomApiKey => 0);
    $prefs->set(apiKey => 'fixtureupdated');
    is_deeply(Plugins::LastFmGuidance::Provider::guidance_provider_process_environment_v1({}, {}),
        { BLISS_GUIDANCE_LASTFM_API_KEY => 'fixtureupdated' }, 'provider reads current saved key even if LastMix uses built-in key');
    $guidance->set(source => 'lastmix');
};

sub acquire {
    my $dir = tempdir(CLEANUP => 1);
    my $path = File::Spec->catfile($dir, 'evidence.json');
    my @completed;
    Plugins::LastFmGuidance::Provider::guidance_provider_acquire_artifacts_v1({}, {
        source_tracks => [{ id => 'seed-1', artist => 'Seed Artist', title => 'Seed Song',
            recording_mbid => 'recording-1', artist_mbids => ['artist-1'] }],
        candidate_tracks => [{ candidate_id => 'candidate-1', artist => 'Related Artist',
            title => 'Related Song', recording_mbid => 'recording-2', artist_mbids => ['artist-2'] }],
        artifact_path => $path,
    }, sub { push @completed, shift });
    drain_http();
    is(scalar @completed, 1, 'provider completes exactly once');
    my $result = $completed[0] || {};
    ok($result->{available}, 'provider acquisition completes without throwing');
    is($result->{artifacts}[0]{kind}, 'resolved-lastfm-evidence-v1', 'resolved evidence artifact');
    open my $fh, '<', $path or die "Cannot read artifact: $!";
    binmode $fh;
    local $/;
    my $bytes = <$fh>;
    close $fh;
    is($result->{artifacts}[0]{sha256}, sha256_hex($bytes), 'artifact digest matches contents');
    return ($result, decode_json($bytes));
}

subtest 'real upstream produces candidate-resolved evidence' => sub {
    reset_http({ body => $track_body }, { body => $artist_body });
    my ($result, $bundle) = acquire();
    is($result->{statistics}{failures}, 0, 'no failures');
    is(scalar @{$bundle->{edges}}, 2, 'one recording and one artist edge');
    is_deeply([map { $_->{resolved_candidate_id} } @{$bundle->{edges}}],
        ['candidate-1', 'candidate-1'], 'edges resolved to expected candidate');
    is_deeply([map { $_->{raw_score} } @{$bundle->{edges}}], [0.9, 0.8], 'similarity scores preserved');
    is_deeply([map { $_->{candidate}{mbid} } @{$bundle->{edges}}], ['recording-2', 'artist-2'], 'MBIDs preserved');
};

subtest 'failed and empty responses are safe' => sub {
    reset_http({ body => { error => 6, message => 'not found' } },
        { code => 503, body => { error => 11, message => 'unavailable' } },
        { body => $artist_body });
    my ($result, $bundle) = acquire();
    is($result->{statistics}{failures}, 1, 'track failure counted');
    is($bundle->{providers}[0]{state}, 'partial', 'successful artist evidence survives failed track lookup');
    is(scalar @{$bundle->{edges}}, 1, 'one artist edge remains');

    reset_http({ body => { similartracks => { track => [] } } },
        { body => { similarartists => { artist => [] } } });
    ($result, $bundle) = acquire();
    is($result->{statistics}{failures}, 0, 'empty lists are not errors');
    is_deeply($bundle->{edges}, [], 'no spurious evidence');
};

subtest 'disabled upstream is rejected' => sub {
    local @Slim::Utils::PluginManager::ENABLED = ();
    my $result;
    Plugins::LastFmGuidance::Provider::guidance_provider_acquire_artifacts_v1({}, {}, sub { $result = shift });
    ok(!$result->{available}, 'disabled LastMix cannot be selected');
};

done_testing();
