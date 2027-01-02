use strict;
use warnings;
use File::Temp qw(tempfile tempdir);
use JSON::PP qw(decode_json encode_json);
use Test::More;
use lib '.';

{
    package TestPrefs;
    sub new { bless { values => {} }, shift }
    sub init { }
    sub get { $_[0]->{values}{$_[1]} }
    sub set { $_[0]->{values}{$_[1]} = $_[2] }

    package Slim::Utils::Prefs;
    our $PREFS = TestPrefs->new;
    our $LASTMIX_PREFS = TestPrefs->new;
    sub import { }
    sub preferences { return $_[0] eq 'plugin.lastmix' ? $LASTMIX_PREFS : $PREFS }
    $INC{'Slim/Utils/Prefs.pm'} = __FILE__;

    package TestLog;
    sub new { bless { lines => [] }, shift }
    sub is_debug { 1 }
    sub is_info { 1 }
    sub debug { push @{$_[0]{lines}}, ['debug', $_[1]] }
    sub info { push @{$_[0]{lines}}, ['info', $_[1]] }
    sub warn { push @{$_[0]{lines}}, ['warning', $_[1]] }
    sub error { push @{$_[0]{lines}}, ['error', $_[1]] }

    package Slim::Utils::Log;
    our $LOGGER = TestLog->new;
    sub addLogCategory { return $LOGGER }
    $INC{'Slim/Utils/Log.pm'} = __FILE__;
}

require 'LastFmGuidance/Provider.pm';
require 'LastFmGuidance/LastMixCache.pm';
$INC{'Plugins/LastFmGuidance/LastMixCache.pm'} = 'LastFmGuidance/LastMixCache.pm';

my $descriptor = Plugins::LastFmGuidance::Provider::guidance_provider_descriptor_v1();
is($descriptor->{protocol_version}, 1, 'publishes descriptor protocol v1');
is($descriptor->{native_spi}{spi_version}, 3, 'native descriptor requires guidance SPI v3');
is($descriptor->{native_spi}{protocol}, 'bliss-guidance-jsonl-v3', 'native protocol is v3');
is($descriptor->{native_spi}{host_budget_ms}, 12000, 'host budget covers the native acquisition deadline');
is($descriptor->{presentation}{channel_labels}{lastfm_artist}, 'GUIDANCE_LASTFM_CHANNEL_ARTIST',
    'artist channel has a provider-owned translation token');
is_deeply($descriptor->{presentation}{similarity_logging}, {
    source_label=>'Last.fm', compact_label=>'last.fm',
    channel_roles=>{lastfm_artist=>'artist', lastfm_track=>'track'},
}, 'generic hosts can present Last.fm similarity without a provider-name branch');
is($descriptor->{presentation}{explanations}{'lastfm.similar_track'}, 'GUIDANCE_LASTFM_EXPLANATION_TRACK',
    'track explanation has a provider-owned translation token');
is($descriptor->{provider_id}, 'lastfm', 'publishes stable Last.fm provider ID');
is($descriptor->{display_name}, 'Bliss Guidance: Last.fm', 'publishes the Bliss Guidance display name');
is($descriptor->{settings_uri}, 'plugins/LastFmGuidance/settings/lastfmguidance.html', 'owns a separate provider settings page');
is_deeply($descriptor->{capabilities}, [qw(lastfm_similarity lastfm_acquisition)], 'declares Last.fm similarity and acquisition capabilities');
is_deeply($descriptor->{native_spi}{channels}, {
    similar_track => 'lastfm_track',
    similar_artist => 'lastfm_artist',
}, 'maps Last.fm relations to stable native guidance channels');

my %controls = map { $_->{key} => $_ } @{$descriptor->{controls}};
is_deeply($controls{source}{values}, [qw(lastmix api_key)], 'source selector exposes LastMix and API Key');
is_deeply($controls{source}{option_labels}, {
    lastmix => 'GUIDANCE_LASTFM_SOURCE_LASTMIX',
    api_key => 'GUIDANCE_LASTFM_SOURCE_API_KEY',
}, 'source enum publishes localized labels for generic host renderers');
is($controls{source}{host_overridable}, 0,
    'acquisition source belongs only to the provider settings');
is($controls{lastfm_track_influence}{factory_default}, 25, 'track guidance defaults to 25 percent');
is($controls{lastfm_track_influence}{guidance_signal_interpretation}, 'positive_score', 'track policy uses the observed similarity strength');
is($controls{lastfm_track_influence}{guidance_confidence_handling}, 'ignore', 'track policy retains its established confidence behavior');
is($controls{lastfm_track_influence}{guidance_combination}, 'independent', 'track policy combines independently');
is($controls{lastfm_artist_mode}{factory_default}, 'target_share', 'artist strategy defaults to target share');
is_deeply($controls{lastfm_artist_mode}{option_labels}, {
    target_share => 'GUIDANCE_LASTFM_ARTIST_MODE_TARGET_SHARE',
    bounded_influence => 'GUIDANCE_LASTFM_ARTIST_MODE_BOUNDED',
}, 'artist-mode enum publishes localized labels for generic host renderers');
is($controls{lastfm_artist_level}{factory_default}, 75, 'artist guidance defaults to 75 percent');
is($controls{lastfm_artist_level}{guidance_policy}, 'target_share_or_bounded',
    'artist level publishes the shared target-share or bounded policy contract');
is($controls{lastfm_artist_level}{guidance_mode_key}, 'lastfm_artist_mode',
    'artist level identifies the provider-owned strategy control');
is($controls{lastfm_artist_level}{guidance_signal_interpretation}, 'positive_presence', 'artist policy uses endorsement presence');
is($controls{lastfm_artist_level}{guidance_confidence_handling}, 'ignore', 'artist policy retains its established confidence behavior');
is($controls{lastfm_artist_level}{guidance_combination}, 'independent', 'artist policy combines independently');

my $defaults = Plugins::LastFmGuidance::Provider::guidance_provider_defaults_v1();
is($defaults->{source}, 'lastmix', 'LastMix is the provider default source');
is($defaults->{lastfm_track_influence}, 25, 'track default is available before settings are saved');
is($defaults->{lastfm_artist_level}, 75, 'artist default is available before settings are saved');
is($defaults->{retrieval_policy}, 'online_with_cache', 'API-key graph defaults to online read-through');
is($defaults->{storage_scope}, 'all_returned_artists', 'API-key graph stores all returned artists by default');
is($defaults->{artist_result_limit}, 25, 'API-key graph defaults to 25 similar artists');
is($defaults->{data_budget_mb}, 100, 'API-key graph defaults to the 100 MB service cap');
ok(!exists $controls{retrieval_policy}, 'graph retrieval policy is provider-owned and not host-overridable');

$Slim::Utils::Prefs::PREFS->set(source => 'api_key');
$Slim::Utils::Prefs::PREFS->set(api_key => 'test-direct-api-key');
my $environment = Plugins::LastFmGuidance::Provider::guidance_provider_process_environment_v1({}, {});
is_deeply($environment, { BLISS_GUIDANCE_LASTFM_API_KEY => 'test-direct-api-key' }, 'direct mode supplies the API key only as launch environment');
ok(!exists $defaults->{api_key}, 'shared defaults do not expose the stored API key');

{
    package Slim::Utils::PluginManager;
    our @ENABLED;
    sub enabledPlugins { return @ENABLED; }
    $INC{'Slim/Utils/PluginManager.pm'} = __FILE__;
}

@Slim::Utils::PluginManager::ENABLED = ();
ok(!Plugins::LastFmGuidance::Provider::_lastmix_available(), 'missing LastMix is detected rather than silently switching source');
@Slim::Utils::PluginManager::ENABLED = ('Plugins::LastMix::Plugin');
ok(Plugins::LastFmGuidance::Provider::_lastmix_available(), 'enabled LastMix is detected as the selected source backend');
{
    $Slim::Utils::Prefs::PREFS->set(api_key_source => 'lastmix');
    $Slim::Utils::Prefs::LASTMIX_PREFS->set(apiKey => 'lastmix-custom-key');
    $Slim::Utils::Prefs::LASTMIX_PREFS->set(useCustomApiKey => 0);
    is_deeply(Plugins::LastFmGuidance::Provider::guidance_provider_process_environment_v1({ source => 'api_key' }, {}),
        { BLISS_GUIDANCE_LASTFM_API_KEY => 'lastmix-custom-key' },
        'direct acquisition uses the configured LastMix key even when LastMix does not use it');
    $Slim::Utils::Prefs::LASTMIX_PREFS->set(apiKey => 'changed-key');
    is(Plugins::LastFmGuidance::Provider::guidance_provider_process_environment_v1({ source => 'api_key' }, {})->{BLISS_GUIDANCE_LASTFM_API_KEY},
        'changed-key', 'reads the current LastMix key rather than copying it');
    $Slim::Utils::Prefs::LASTMIX_PREFS->set(apiKey => '  ');
    is_deeply(Plugins::LastFmGuidance::Provider::guidance_provider_process_environment_v1({ source => 'api_key' }, {}), {},
        'a blank LastMix key does not silently fall back to the provider key');
    $Slim::Utils::Prefs::LASTMIX_PREFS->set(apiKey => 'lastmix-custom-key');
    @Slim::Utils::PluginManager::ENABLED = ();
    is_deeply(Plugins::LastFmGuidance::Provider::guidance_provider_process_environment_v1({ source => 'api_key' }, {}),
        { BLISS_GUIDANCE_LASTFM_API_KEY => 'lastmix-custom-key' },
        'direct acquisition can use the saved key even when LastMix is not enabled');
    @Slim::Utils::PluginManager::ENABLED = ('Plugins::LastMix::Plugin');
    $Slim::Utils::Prefs::PREFS->set(api_key_source => 'provider');
}
$Slim::Utils::Prefs::PREFS->set(source => 'lastmix');

{
    package Plugins::LastMix::LFM;
    sub getSimilarTracks {
        my ($class, $callback, $args) = @_;
        $callback->({ similartracks => { track => [{
            name => 'Related Song', mbid => 'recording-mbid-2', match => 0.9,
            artist => { name => 'Related Artist', mbid => 'artist-mbid-2' },
        }] } });
    }
    sub getSimilarArtists {
        my ($class, $callback, $args) = @_;
        $callback->({ similarartists => { artist => [{
            name => 'Related Artist', mbid => 'artist-mbid-2', match => 0.8,
        }] } });
    }
    $INC{'Plugins/LastMix/LFM.pm'} = __FILE__;
}

is(Plugins::LastFmGuidance::Provider::_lastmix_api_error(), '',
    'runtime check accepts both required LastMix methods');
{
    no warnings 'redefine';
    local *Plugins::LastMix::LFM::getSimilarArtists;
    like(Plugins::LastFmGuidance::Provider::_lastmix_api_error(), qr/missing getSimilarArtists/,
        'runtime check identifies the missing upstream method');
    my $result;
    Plugins::LastFmGuidance::Provider::guidance_provider_acquire_artifacts_v1(
        { source => 'lastmix' },
        { artifact_path => 'unused-incompatible-lastmix.json', source_tracks => [] },
        sub { $result = shift },
    );
    ok(!$result->{available}, 'incompatible LastMix is rejected without calling it');
    like($result->{diagnostic}, qr/missing getSimilarArtists/, 'acquisition returns a useful diagnostic');
}
is(Plugins::LastFmGuidance::Provider::_lastmix_api_error(), '', 'runtime check recovers when method is restored');

{
    no warnings 'redefine';
    my $artist_calls = 0;
    local *Plugins::LastFmGuidance::Provider::_read_artist_cache = sub {
        my ($artists, $callback) = @_;
        $callback->([{index=>0, direct=>{source=>'api_key', validated_at=>time(), expires_at=>time()+3600,
            requested_limit=>100, actual_result_count=>1, empty=>0,
            results=>[{name=>'Cached Artist',mbid=>'cached-id',rank=>1,score=>0.9}]}}]);
    };
    local *Plugins::LastMix::LFM::getSimilarArtists = sub { $artist_calls++; $_[1]->({error=>8}) };
    my ($fh, $path) = tempfile(); close $fh;
    my $result;
    Plugins::LastFmGuidance::Provider::guidance_provider_acquire_artifacts_v1(
        {source=>'lastmix'}, {source_tracks=>[{id=>'seed',artist=>'Seed Artist'}],artifact_path=>$path},
        sub { $result=shift });
    ok($result->{available}, 'cached artist evidence completes acquisition');
    is($artist_calls, 0, 'fresh cached artist evidence avoids LastMix artist requests');
    my $bundle = decode_json(do {open my $in, '<', $path or die $!; local $/; <$in>});
    is(scalar @{$bundle->{edges}}, 2, 'cached artist produces the two existing evidence contexts');
    is(scalar @{$bundle->{artist_observations}}, 0, 'reading cached evidence does not persist it again');
    unlink $path;
}
{
    no warnings 'redefine';
    local *Plugins::LastFmGuidance::Provider::_read_artist_cache = sub {
        $_[1]->([{index=>0, direct=>{source=>'api_key',validated_at=>time()-10000,expires_at=>1,
            requested_limit=>25,actual_result_count=>1,empty=>0,
            results=>[{name=>'Old Artist',rank=>1,score=>0.5}]}}]);
    };
    local *Plugins::LastMix::LFM::getSimilarArtists = sub { $_[1]->({error=>8}) };
    $Slim::Utils::Prefs::PREFS->set(retrieval_policy=>'offline_preferred');
    my ($fh, $path) = tempfile(); close $fh;
    my $result;
    Plugins::LastFmGuidance::Provider::guidance_provider_acquire_artifacts_v1(
        {source=>'lastmix'}, {source_tracks=>[{id=>'seed',artist=>'Seed Artist'}],artifact_path=>$path}, sub {$result=shift});
    my $bundle = decode_json(do {open my $in, '<', $path or die $!; local $/; <$in>});
    is(scalar @{$bundle->{edges}}, 2, 'offline-preferred uses stale artist evidence after LastMix fails');
    is($bundle->{providers}[0]{failure_count}, 1, 'LastMix failure remains visible when stale data is used');
    $Slim::Utils::Prefs::PREFS->set(retrieval_policy=>'online_with_cache');
    Plugins::LastFmGuidance::Provider::guidance_provider_acquire_artifacts_v1(
        {source=>'lastmix'}, {source_tracks=>[{id=>'seed',artist=>'Seed Artist'}],artifact_path=>$path}, sub {$result=shift});
    $bundle = decode_json(do {open my $in, '<', $path or die $!; local $/; <$in>});
    is(scalar @{$bundle->{edges}}, 0, 'online-with-cache does not use stale data after LastMix fails');
    unlink $path;
    $Slim::Utils::Prefs::PREFS->set(retrieval_policy=>undef);
}

my ($artifact_fh, $artifact_path) = tempfile();
close $artifact_fh;
my $acquisition;
Plugins::LastFmGuidance::Provider::guidance_provider_acquire_artifacts_v1(
    { source => 'lastmix' },
    {
        source_tracks => [{
            id => 'lms-track-1', artist => 'Seed Artist', title => 'Seed Song',
            recording_mbid => 'recording-mbid-1', artist_mbids => ['artist-mbid-1'],
        }],
        candidate_tracks => [{
            candidate_id => 'candidate-1', artist => 'Related Artist', title => 'Related Song',
            recording_mbid => 'recording-mbid-2', artist_mbids => ['artist-mbid-2'],
        }],
        artifact_path => $artifact_path,
    },
    sub { $acquisition = shift; },
);
ok($acquisition->{available}, 'LastMix acquisition completes as an available provider result');
is($acquisition->{artifacts}[0]{kind}, 'resolved-lastfm-evidence-v1', 'LastMix acquisition returns a candidate-resolved evidence artifact');
my $artifact_text = do { open my $fh, '<', $artifact_path or die $!; local $/; <$fh> };
my $artifact = decode_json($artifact_text);
cmp_ok($artifact->{artist_observations}[0]{observed_at_ms}, '>', 0, 'LastMix observation has a local receipt timestamp');
delete $artifact->{artist_observations}[0]{observed_at_ms};
is_deeply($artifact->{artist_observations}, [{
    artist => 'Seed Artist', artist_mbid => 'artist-mbid-1',
    similar => [{name => 'Related Artist', mbid => 'artist-mbid-2', score => 0.8}],
}], 'LastMix artifact retains complete artist observations for background graph persistence');
{
    no warnings 'redefine';
    local *Plugins::LastMix::LFM::getSimilarArtists = sub { $_[1]->({error => 8}) };
    my ($failed_fh, $failed_path) = tempfile(); close $failed_fh;
    my $failed;
    Plugins::LastFmGuidance::Provider::guidance_provider_acquire_artifacts_v1(
        {source => 'lastmix'}, {source_tracks => [{id => 'seed', artist => 'Seed Artist'}], artifact_path => $failed_path},
        sub { $failed = shift });
    my $failed_artifact = decode_json(do { open my $fh, '<', $failed_path or die $!; local $/; <$fh> });
    is_deeply($failed_artifact->{artist_observations}, [], 'failed LastMix artist lookup creates no graph observation');
}
{
    no warnings 'redefine';
    local *Plugins::LastFmGuidance::Provider::_read_artist_cache = sub { $_[1]->([]) };
    my $response = {similarartists=>{artist=>[]}};
    local *Plugins::LastMix::LFM::getSimilarArtists = sub { $_[1]->($response) };
    my ($fh, $path) = tempfile(); close $fh;
    my $result;
    Plugins::LastFmGuidance::Provider::guidance_provider_acquire_artifacts_v1(
        {source=>'lastmix'}, {source_tracks=>[{id=>'seed',artist=>'Seed Artist'}],artifact_path=>$path}, sub {$result=shift});
    my $bundle = decode_json(do {open my $in, '<', $path or die $!; local $/; <$in>});
    ok($bundle->{artist_observations}[0]{valid_empty}, 'a validated empty LastMix response is persisted for its retry interval');
    $response = {similarartists=>{}};
    Plugins::LastFmGuidance::Provider::guidance_provider_acquire_artifacts_v1(
        {source=>'lastmix'}, {source_tracks=>[{id=>'seed',artist=>'Seed Artist'}],artifact_path=>$path}, sub {$result=shift});
    $bundle = decode_json(do {open my $in, '<', $path or die $!; local $/; <$in>});
    is(scalar @{$bundle->{artist_observations}}, 0, 'malformed response is not persisted as an empty result');
    unlink $path;
}
{
    no warnings 'redefine';
    local *Plugins::LastFmGuidance::Provider::_read_artist_cache = sub { $_[1]->([]) };
    local *Plugins::LastMix::LFM::getSimilarArtists = sub { $_[1]->({similarartists=>{artist=>[
        {name=>'One',match=>0.9},{name=>'Two',match=>0.8}]}}) };
    $Slim::Utils::Prefs::PREFS->set(artist_result_limit=>1);
    my ($fh, $path) = tempfile(); close $fh;
    Plugins::LastFmGuidance::Provider::guidance_provider_acquire_artifacts_v1(
        {source=>'lastmix'}, {source_tracks=>[{id=>'seed',artist=>'Seed Artist'}],artifact_path=>$path}, sub {});
    my $bundle = decode_json(do {open my $in, '<', $path or die $!; local $/; <$in>});
    is(scalar @{$bundle->{edges}}, 2, 'LastMix guidance honors a smaller configured artist limit');
    is(scalar @{$bundle->{artist_observations}[0]{similar}}, 1, 'LastMix stores only the configured artist limit');
    $Slim::Utils::Prefs::PREFS->set(artist_result_limit=>undef);
    unlink $path;
}
is(scalar @{$artifact->{edges}}, 2, 'LastMix acquisition writes one resolved recording and artist observation per candidate');
is_deeply(
    [ map { $_->{resolved_candidate_id} } @{$artifact->{edges}} ],
    ['candidate-1', 'candidate-1'],
    'LastMix evidence is resolved only against the bounded host candidate set',
);
{
    my ($generic_fh, $generic_path) = tempfile();
    close $generic_fh;
    my $generic_result;
    Plugins::LastFmGuidance::Provider::guidance_provider_acquire_artifacts_v1(
        {source=>'lastmix'}, {
            artifact_path=>$generic_path,
            anchors=>[{anchor_id=>'seed-1', candidate_id=>'seed-url', artist=>'Seed Artist', title=>'Seed Song',
                recording_mbid=>'recording-mbid-1', artist_mbids=>['artist-mbid-1']}],
            candidates=>[{candidate_id=>'candidate-1', artist=>'Related Artist', title=>'Related Song',
                recording_mbid=>'recording-mbid-2', artist_mbids=>['artist-mbid-2']}],
        }, sub { $generic_result = shift });
    ok($generic_result->{available}, 'LastMix accepts the generic frozen host cohort');
    if ($generic_result->{available}) {
        open my $generic_in, '<', $generic_path or die $!;
        my $generic_artifact = decode_json(do { local $/; <$generic_in> });
        close $generic_in;
        ok(scalar(grep { $_->{source}{kind} eq 'recording' && $_->{source}{id} eq 'seed-1'
                && $_->{resolved_candidate_id} eq 'candidate-1' } @{$generic_artifact->{edges}}),
            'recording evidence retains the exact frozen anchor and candidate IDs');
        no warnings 'redefine';
        local *Plugins::LastFmGuidance::Provider::_provider_status_for_source = sub { {available=>1, program=>'/trusted/provider'} };
        my $config = Plugins::LastFmGuidance::Provider::guidance_provider_native_spi_config_v1(
            {source=>'lastmix'}, {provider_artifacts=>$generic_result->{artifacts},
                anchors=>[], anchor_tracks=>[], candidate_tracks=>[]});
        is_deeply($config->{artifacts}, $generic_result->{artifacts}, 'generic acquired artifact reaches the native provider');
        ok($config->{options}{include_seed_artist}, 'frozen job bindings retain Lab source-artist continuity');
        ok($config->{options}{store_path}, 'LastMix background persistence receives the trusted graph path');
        ok($config->{options}{budget_bytes}, 'LastMix background persistence receives the configured data budget');
        ok($config->{options}{storage_scope}, 'LastMix background persistence receives the configured artist scope');
    } else {
        fail('recording evidence retains the exact frozen anchor and candidate IDs');
        fail('generic acquired artifact reaches the native provider');
        fail('frozen job bindings retain Lab source-artist continuity');
    }
}
{
    my $cache_dir = tempdir(CLEANUP=>1);
    local $Slim::Utils::Prefs::PREFS->{values}{cachedir} = $cache_dir;
    my $generic_result;
    Plugins::LastFmGuidance::Provider::guidance_provider_acquire_artifacts_v1(
        {source=>'lastmix'}, {
            anchors=>[{anchor_id=>'seed-1', artist=>'Seed Artist', title=>'Seed Song'}],
            candidates=>[{candidate_id=>'candidate-1', artist=>'Related Artist', title=>'Related Song'}],
        }, sub { $generic_result = shift });
    ok($generic_result->{available}, 'LastMix can allocate its own private job artifact');
    if ($generic_result->{available}) {
        my $artifact = $generic_result->{artifacts}[0];
        my $lease = $generic_result->{artifact_lease_v1};
        ok(-f $artifact->{path} && ref($lease) eq 'HASH', 'provider returns a durable lease for the artifact');
        my $registered;
        no warnings 'redefine';
        local *Plugins::LastFmGuidance::Provider::_provider_status_for_source = sub { {available=>1, program=>'/trusted/provider'} };
        Plugins::LastFmGuidance::Provider::guidance_provider_native_spi_config_v1({source=>'lastmix'}, {
            provider_artifacts=>$generic_result->{artifacts}, provider_artifact_lease_v1=>$lease,
            register_resource_lease_v1=>sub { $registered = shift; 1 },
        });
        ok($registered && $registered->{durable}, 'native factory registers the artifact lease with the host');
        ok(-f $artifact->{path}, 'native artifact remains until the host proves reader completion');
        my $recover = Plugins::LastFmGuidance::Provider->can('guidance_provider_recover_artifact_lease_v1');
        my $recovered = $recover && $recover->([$artifact]);
        ok(ref($recovered) eq 'HASH' && ref($recovered->{release}) eq 'CODE',
            'the provider reconstructs a lease for its own matching artifact');
        ok(-f $artifact->{path}, 'lease reconstruction itself does not delete the artifact');
        ok(!$recover || !$recover->([{%$artifact, sha256=>('0' x 64)}]),
            'a mismatching digest cannot reconstruct a lease');
        ok(!$recover || !$recover->([{%$artifact, path=>'/tmp/untrusted/evidence.json'}]),
            'an outside path cannot reconstruct a provider lease');
        if ($recovered) {
            open my $tamper, '>>', $artifact->{path} or die $!;
            print {$tamper} 'tampered';
            close $tamper;
            my $released = eval { $recovered->{release}->(); 1 };
            ok(!$released && -f $artifact->{path}, 'a changed artifact is retained during recovery');
        } else {
            fail('a changed artifact is retained during recovery');
        }
        $registered->{release}->();
        ok(!-e $artifact->{path}, 'release removes the private artifact');
    } else {
        fail($_) for ('provider returns a durable lease for the artifact',
            'native factory registers the artifact lease with the host',
            'native artifact remains until the host proves reader completion',
            'release removes the private artifact');
    }
}
{
    my $cache_dir = tempdir(CLEANUP=>1);
    local $Slim::Utils::Prefs::PREFS->{values}{cachedir} = $cache_dir;
    my $result;
    Plugins::LastFmGuidance::Provider::guidance_provider_acquire_artifacts_v1(
        {source=>'lastmix'}, {anchors=>[{anchor_id=>'seed-1',artist=>'Seed Artist',title=>'Seed Song'}],
            candidates=>[{candidate_id=>'candidate-1',artist=>'Related Artist',title=>'Related Song'}]},
        sub { $result=shift });
    my $artifact = $result->{artifacts}[0];
    my $lease = Plugins::LastFmGuidance::Provider::guidance_provider_recover_artifact_lease_v1([$artifact]);
    ok($lease && $lease->{release}->(), 'a verified recovered lease releases its artifact');
    ok(!-e $artifact->{path}, 'recovered release removes the exact artifact');
    ok($lease->{release}->(), 'recovered release is idempotent in the same process');
}
{
    my $cache_dir = tempdir(CLEANUP=>1);
    local $Slim::Utils::Prefs::PREFS->{values}{cachedir} = $cache_dir;
    my $result;
    Plugins::LastFmGuidance::Provider::guidance_provider_acquire_artifacts_v1(
        {source=>'lastmix'}, {anchors=>[{anchor_id=>'seed-1',artist=>'Seed Artist',title=>'Seed Song'}],
            candidates=>[{candidate_id=>'candidate-1',artist=>'Related Artist',title=>'Related Song'}]},
        sub { $result=shift });
    my $artifact = $result->{artifacts}[0];
    unlink $artifact->{path} or die $!;
    my $lease = Plugins::LastFmGuidance::Provider::guidance_provider_recover_artifact_lease_v1([$artifact]);
    ok($lease && $lease->{release}->(), 'recovery completes an interrupted unlink before removing the empty directory');
    ok(!-d File::Basename::dirname($artifact->{path}), 'interrupted cleanup leaves no directory behind');
}
ok(
    scalar(grep { $_->[1] eq 'Last.fm: got 1 similar tracks for "Seed Artist - Seed Song"' }
        @{$Slim::Utils::Log::LOGGER->{lines}}),
    'LastMix acquisition logs bounded similar-track results in the provider category',
);
ok(
    scalar(grep { $_->[1] eq 'Last.fm: got 1 similar artists for "Seed Artist"' }
        @{$Slim::Utils::Log::LOGGER->{lines}}),
    'LastMix acquisition logs bounded similar-artist results in the provider category',
);

is_deeply(
    Plugins::LastFmGuidance::Provider::guidance_provider_process_environment_v1({ source => 'api_key' }, {}),
    {},
    'a stale host source override cannot select direct acquisition',
);
my $status = Plugins::LastFmGuidance::Provider::guidance_provider_status_v1();
is($status->{reason}, 'native_binary_missing', 'missing native binary is reported before a host can start the provider');

{
    my ($binary_fh, $binary_path) = tempfile();
    close $binary_fh;
    chmod 0755, $binary_path;
    no warnings 'redefine';
    local *Plugins::LastFmGuidance::Provider::_program_path = sub { return $binary_path };
    local *Plugins::LastFmGuidance::Provider::_binary_version = sub {
        return '{"provider_id":"lastfm-guidance","spi_version":3,"acquisition_modes":["artifact","direct"],"channel_policies":{"lastfm_track":["bounded_influence"],"lastfm_artist":["bounded_influence","target_share"]}}';
    };
    $Slim::Utils::Prefs::PREFS->set(source => 'lastmix');
    is(Plugins::LastFmGuidance::Provider::guidance_provider_status_v1()->{reason}, 'native_binary_incompatible',
        'LastMix mode rejects a native provider that cannot persist artist observations');
    {
        no warnings 'redefine';
        local *Plugins::LastFmGuidance::Provider::_binary_version = sub {
            return '{"provider_id":"lastfm-guidance","spi_version":3,"acquisition_modes":["artifact","direct"],"offline_graph_schema_version":3,"lastmix_artist_persistence":true,"graph_commands":["status","sync","compact","delete"],"channel_policies":{"lastfm_track":["bounded_influence"],"lastfm_artist":["bounded_influence","target_share"]}}';
        };
        is(Plugins::LastFmGuidance::Provider::guidance_provider_status_v1()->{reason}, 'native_binary_incompatible',
            'LastMix mode rejects a provider without the cache lookup capability');
    }
    {
        local *Plugins::LastFmGuidance::Provider::_binary_version = sub {
            return '{"provider_id":"lastfm-guidance","spi_version":3,"acquisition_modes":["artifact","direct"],"offline_graph_schema_version":4,"lastmix_artist_persistence":true,"lastmix_artist_cache_lookup":true,"graph_commands":["status","sync","compact","delete"],"channel_policies":{"lastfm_track":["bounded_influence"],"lastfm_artist":["bounded_influence","target_share"]}}';
        };
        ok(Plugins::LastFmGuidance::Provider::guidance_provider_status_v1()->{available},
            'LastMix mode accepts the cache-capable native provider');
    }
}

{
    my ($binary_fh, $binary_path) = tempfile();
    close $binary_fh;
    chmod 0755, $binary_path;
    no warnings 'redefine';
    local *Plugins::LastFmGuidance::Provider::_program_path = sub { return $binary_path };
    local *Plugins::LastFmGuidance::Provider::_binary_version = sub {
        return '{"schema_version":1,"program":"bliss-guidance-lastfm","version":"0.1.2","provider_id":"lastfm-guidance","spi_version":2}';
    };
    $Slim::Utils::Prefs::PREFS->set(source => 'api_key');
    $Slim::Utils::Prefs::PREFS->set(api_key => 'test-direct-api-key');
    my $incompatible = Plugins::LastFmGuidance::Provider::guidance_provider_status_v1();
    is($incompatible->{reason}, 'native_binary_incompatible',
        'a native provider without direct acquisition and policy capabilities is rejected');
}

{
    my ($binary_fh, $binary_path) = tempfile();
    close $binary_fh;
    chmod 0755, $binary_path;
    no warnings 'redefine';
    local *Plugins::LastFmGuidance::Provider::_program_path = sub { return $binary_path };
    local *Plugins::LastFmGuidance::Provider::_binary_version = sub {
        return '{"schema_version":1,"program":"bliss-guidance-lastfm","version":"0.1.3","provider_id":"lastfm-guidance","spi_version":3,"acquisition_modes":["artifact","direct"],"offline_graph_schema_version":2,"graph_commands":["status","sync","compact","delete"],"channel_policies":{"lastfm_track":["bounded_influence"],"lastfm_artist":["bounded_influence","target_share"]}}';
    };
    $Slim::Utils::Prefs::PREFS->set(source => 'api_key');
    $Slim::Utils::Prefs::PREFS->set(api_key => 'test-direct-api-key');
    my $compatible = Plugins::LastFmGuidance::Provider::guidance_provider_status_v1();
    ok($compatible->{available},
        'an API-key provider declaring acquisition, policy, and offline-graph capabilities is accepted');
    $Slim::Utils::Prefs::PREFS->set(artist_refresh_days => 30);
    is(Plugins::LastFmGuidance::Provider::guidance_provider_status_v1()->{reason}, 'native_binary_incompatible',
        'an old native provider cannot silently ignore a configured refresh target');
    $Slim::Utils::Prefs::PREFS->set(artist_refresh_days => 0);
    $Slim::Utils::Prefs::PREFS->set(api_key_source => 'lastmix');
    $Slim::Utils::Prefs::LASTMIX_PREFS->set(apiKey => '');
    is(Plugins::LastFmGuidance::Provider::guidance_provider_status_v1()->{reason}, 'api_key_missing',
        'selected LastMix key source is unavailable when the custom key is missing, even with a provider key configured');
    $Slim::Utils::Prefs::LASTMIX_PREFS->set(apiKey => 'lastmix-custom-key');
    ok(Plugins::LastFmGuidance::Provider::guidance_provider_status_v1()->{available},
        'provider status accepts a configured LastMix custom key');
    $Slim::Utils::Prefs::PREFS->set(api_key_source => 'provider');
}

{
    my ($binary_fh, $binary_path) = tempfile();
    close $binary_fh;
    chmod 0755, $binary_path;
    no warnings 'redefine';
    local *Plugins::LastFmGuidance::Provider::_program_path = sub { return $binary_path };
    local *Plugins::LastFmGuidance::Provider::_binary_version = sub {
        return '{"schema_version":1,"program":"bliss-guidance-lastfm","version":"0.1.3","provider_id":"lastfm-guidance","spi_version":3,"acquisition_modes":["artifact","direct"],"channel_policies":{"lastfm_track":["bounded_influence"],"lastfm_artist":["bounded_influence","target_share"]}}';
    };
    $Slim::Utils::Prefs::PREFS->set(source => 'api_key');
    my $incompatible = Plugins::LastFmGuidance::Provider::guidance_provider_status_v1();
    is($incompatible->{reason}, 'native_binary_incompatible',
        'API-key mode rejects a pre-graph native provider');
}

{
    no warnings 'redefine';
    local *Plugins::LastFmGuidance::Provider::_provider_status_for_source = sub {
        return { available => 1, program => '/trusted/bin/bliss-guidance-lastfm' };
    };
    local *Plugins::LastFmGuidance::Provider::_library_db_path = sub { return '/trusted/library.db' };
    $Slim::Utils::Prefs::PREFS->set(source => 'api_key');
    $Slim::Utils::Prefs::PREFS->set(api_key => 'test-direct-api-key');
    my $config = Plugins::LastFmGuidance::Provider::guidance_provider_native_spi_config_v1(
        {
            source => 'api_key',
            lastfm_track_influence => 25,
            lastfm_artist_mode => 'bounded_influence',
            lastfm_artist_level => 75,
        },
        {},
    );
    is_deeply($config->{artifacts}, [], 'direct API mode does not require a LastMix artifact');
    cmp_ok($config->{timeout_ms}, '>=', $config->{options}{request_deadline_ms} + 3000,
        'host response timeout leaves at least three seconds beyond acquisition for preparation and response');
    is_deeply($config->{options}, {
        acquisition_mode => 'direct',
        store_path => Plugins::LastFmGuidance::Provider::_graph_store_path(),
        library_db_path => '/trusted/library.db',
        legacy_cache_path => Plugins::LastFmGuidance::Provider::_legacy_cache_path(),
        retrieval_policy => 'online_with_cache',
        artist_result_limit => 25,
        budget_bytes => 100_000_000,
        storage_scope => 'all_returned_artists',
        request_deadline_ms => 5000,
        max_concurrent_requests => 2,
        lastfm_track_influence => 25,
        lastfm_artist_mode => 'bounded_influence',
        lastfm_artist_level => 75,
        diagnostic_level => 'debug',
    }, 'direct API mode passes only trusted non-secret native configuration');
    is($config->{spi_version}, 3, 'native launch configuration requests v3');
    unlike(encode_json($config), qr/test-direct-api-key/,
        'direct native configuration never serializes the API key');
    $Slim::Utils::Prefs::PREFS->set(artist_refresh_days => 30);
    $Slim::Utils::Prefs::PREFS->set(empty_artist_refresh_days => 7);
    my $configured = Plugins::LastFmGuidance::Provider::guidance_provider_native_spi_config_v1({ source => 'api_key' }, {});
    is($configured->{options}{artist_refresh_days}, 30, 'guidance receives the positive-result refresh target');
    is($configured->{options}{empty_artist_refresh_days}, 7, 'guidance receives the empty-result refresh target');
    $Slim::Utils::Prefs::PREFS->set(artist_refresh_days => 0);
    $Slim::Utils::Prefs::PREFS->set(empty_artist_refresh_days => 0);
}

Plugins::LastFmGuidance::Provider::guidance_provider_log_events_v1([
    {
        event_version => 'guidance_log_event_v1', level => 'info', phase => 'prepare',
        event => 'lastfm_lookup_completed', provider_id => 'lastfm-guidance',
        operation => 'artist.getSimilar', source => { label => 'Rotor' },
        cache_state => 'miss', result_count => 25,
    },
    {
        event_version => 'guidance_log_event_v1', level => 'debug', phase => 'score',
        event => 'lastfm_scoring_completed', provider_id => 'lastfm-guidance',
        details => { candidates => 20, similar_track_supported => 1, similar_artist_supported => 4 },
    },
    {
        event_version => 'guidance_log_event_v1', level => 'debug', phase => 'prepare',
        event => 'lastfm_request_json', provider_id => 'lastfm-guidance',
        details => { request => { method => 'artist.getSimilar', api_key => 'must-not-leak' } },
    },
    {
        event_version => 'guidance_log_event_v1', level => 'warning', phase => 'prepare',
        event => 'lastfm_lookup_failed', operation => 'artist.getSimilar',
        source => { label => 'Rotor' }, cache_state => 'miss',
        details => { error => 'HTTP status 429; retryable=yes; retry-after=60s' },
    },
    {
        event_version => 'guidance_log_event_v1', level => 'warning', phase => 'prepare',
        event => 'lastfm_lookup_failed', operation => 'track.getSimilar',
        source => { label => 'Rotor - Test' }, cache_state => 'miss',
        details => { error => 'direct Last.fm request was rejected; HTTP status 403; retryable=no' },
    },
], { host => 'fixture' });
ok(
    scalar(grep { $_->[1] eq 'Last.fm: got 25 similar artists for "Rotor"' }
        @{$Slim::Utils::Log::LOGGER->{lines}}),
    'native lookup event is rendered into the established Last.fm vocabulary',
);
is(Plugins::LastFmGuidance::Provider::_render_log_event({
    event => 'lastfm_lookup_completed', operation => 'artist.getSimilar',
    source => { label => 'Rotor' }, cache_state => 'stale_offline', result_count => 25,
}), 'Last.fm: using stale offline similar artists for "Rotor" (25 results)',
    'expired offline data is identified as cached rather than a fresh network result');
unlike(
    join("\n", map { $_->[1] } @{$Slim::Utils::Log::LOGGER->{lines}}),
    qr/must-not-leak/,
    'provider event rendering redacts API keys defensively',
);
ok(scalar(grep { $_->[0] eq 'warning' && $_->[1] eq 'Last.fm request failed for similar artists "Rotor"; continuing without this result' } @{$Slim::Utils::Log::LOGGER->{lines}}),
    'the existing warning message remains unchanged');
ok(scalar(grep { $_->[0] eq 'debug' && $_->[1] =~ /HTTP status 429/ && $_->[1] =~ /retry-after=60s/ } @{$Slim::Utils::Log::LOGGER->{lines}}),
    'the additional debug line explains the failed request');
ok(scalar(grep { $_->[0] eq 'warning' && $_->[1] =~ /HTTP status 403/ && $_->[1] =~ /Pro/ } @{$Slim::Utils::Log::LOGGER->{lines}}),
    'a rejected lookup reports its HTTP status and possible Pro requirement at warning level');
ok(scalar(grep { $_->[0] eq 'warning' && $_->[1] eq 'Last.fm lookup failed: HTTP status 429' } @{$Slim::Utils::Log::LOGGER->{lines}}),
    'other HTTP failures are reported without attributing them to Pro');
is(Plugins::LastFmGuidance::Provider::_render_log_event({
    event => 'lastfm_prepare_timing', details => {
        local_lookup_ms => 120, online_fetch_ms => 350, total_ms => 510,
        cached => 3, stale_offline => 1, missing => 2,
    },
}), 'Last.fm preparation timing: local=120ms, online=350ms, total=510ms; cached=3, stale=1, missing=2',
    'preparation timing is an additional diagnostic without altering existing log messages');
is(Plugins::LastFmGuidance::Provider::_render_log_event({
    event => 'lastfm_background_refresh', details => { state => 'started' },
}), 'Last.fm background refresh: started', 'reports background refresh scheduling');
is(Plugins::LastFmGuidance::Provider::_render_log_event({
    event => 'lastfm_background_refresh', details => { state => 'failed_to_start' },
}), 'Last.fm background refresh: could not start', 'reports refresh launch failures');
ok(
    scalar(grep { $_->[1] eq 'Last.fm scoring: candidates=20, similar-track supported=1, similar-artist supported=4' }
        @{$Slim::Utils::Log::LOGGER->{lines}}),
    'native score event renders bounded debug diagnostics',
);

done_testing;
