use strict;
use warnings;
use Test::More;
use lib '.';

{
    package TestPrefs;
    sub new { bless { values => {} }, shift }
    sub init {
        my ($self, $defaults) = @_;
        $self->{values}{$_} = $defaults->{$_}
            for grep { !exists $self->{values}{$_} } keys %{$defaults};
    }
    sub get { $_[0]->{values}{$_[1]} }
    sub set { $_[0]->{values}{$_[1]} = $_[2] }

    package Slim::Utils::Prefs;
    my %prefs;
    sub preferences { $prefs{$_[0]} ||= TestPrefs->new }
    $INC{'Slim/Utils/Prefs.pm'} = __FILE__;

    package Slim::Web::Settings;
    sub import { }
    sub new { bless {}, shift }
    sub handler {
        my ($class, $client, $params) = @_;
        if ($params->{saveSettings}) {
            my ($prefs, @keys) = $class->prefs;
            for my $key (@keys) {
                my $param = 'pref_' . $key;
                $prefs->set($key, $params->{$param}) if exists $params->{$param};
            }
        }
        return $params;
    }
    $INC{'Slim/Web/Settings.pm'} = __FILE__;

    package Plugins::LastFmGuidance::GraphJobs;
    sub status { return {progress=>{}} }
    sub graph_status { return {state=>'available',database_bytes=>2000,retained_lastfm_bytes=>1000} }
    $INC{'Plugins/LastFmGuidance/GraphJobs.pm'} = __FILE__;
}

require 'LastFmGuidance/Provider.pm';
$INC{'Plugins/LastFmGuidance/Provider.pm'} = $INC{'LastFmGuidance/Provider.pm'};
require 'LastFmGuidance/PersistenceLog.pm';
$INC{'Plugins/LastFmGuidance/PersistenceLog.pm'} = $INC{'LastFmGuidance/PersistenceLog.pm'};
require 'LastFmGuidance/Settings.pm';

my $render_params = {};
Plugins::LastFmGuidance::Settings->beforeRender($render_params);
is($render_params->{graph_status}{state}, 'available',
    'LastMix settings include the existing graph status');
is($render_params->{graph_status}{database_size}, '2.0 kB',
    'LastMix settings format the existing graph size');

is(Plugins::LastFmGuidance::Settings->name, 'PLUGIN_LASTFMGUIDANCE_NAME', 'provider has its own settings title');
is(Plugins::LastFmGuidance::Settings->page,
    'plugins/LastFmGuidance/settings/lastfmguidance.html',
    'provider owns its separate settings template');

{
    no warnings 'redefine';
    my $original = \&Plugins::LastFmGuidance::Provider::guidance_provider_descriptor_v1;
    local *Plugins::LastFmGuidance::Provider::guidance_provider_descriptor_v1 = sub {
        my $descriptor = $original->();
        push @{$descriptor->{controls}}, {key=>'future_influence',type=>'integer',minimum=>-10,maximum=>10,
            factory_default=>0,host_overridable=>1,render_as=>'number',label_token=>'FUTURE_LABEL',help_token=>'FUTURE_HELP'};
        push @{$descriptor->{controls}}, {key=>'future_flag',type=>'boolean',factory_default=>1,
            host_overridable=>1,label_token=>'FLAG_LABEL',help_token=>'FLAG_HELP'};
        return $descriptor;
    };
    my $params = {};
    Plugins::LastFmGuidance::Settings->beforeRender($params);
    my ($future) = grep { ($_->{key} || '') eq 'future_influence' } @{$params->{provider_guidance_controls} || []};
    is($future && $future->{label_token}, 'FUTURE_LABEL', 'a new declared guidance control appears on the provider page');
    is($future && $future->{render_as}, 'number', 'the provider page preserves the declared control style');
    Plugins::LastFmGuidance::Settings->handler(undef, {saveSettings=>1,pref_future_influence=>-7});
    is(Slim::Utils::Prefs::preferences('plugin.guidancelastfm')->get('future_influence'), -7,
        'a new signed provider guidance setting is saved without a hard-coded key list');
    Slim::Utils::Prefs::preferences('plugin.guidancelastfm')->set('future_flag', 1);
    Plugins::LastFmGuidance::Settings->handler(undef, {saveSettings=>1,pref_future_influence=>0});
    is(Slim::Utils::Prefs::preferences('plugin.guidancelastfm')->get('future_flag'), 0,
        'an unchecked descriptor-defined checkbox is saved as false');
}

open my $template, '<', 'LastFmGuidance/HTML/EN/plugins/LastFmGuidance/settings/lastfmguidance.html'
    or die "Cannot read settings template: $!";
my $template_source = do { local $/; <$template> };
like($template_source, qr/settings\/footer\.html/, 'settings template includes the standard explicit Save footer');
like($template_source, qr/pref_source/, 'settings page renders the LastMix/API Key source selector');
like($template_source, qr/pref_api_key/, 'settings page contains the conditional API key field');
like($template_source, qr/name="pref_api_key_source"/, 'settings page offers the separate API-key source choice');
like($template_source, qr/keySource\.addEventListener\('change', refresh\)/, 'changing API-key source refreshes field visibility immediately');
like($template_source, qr/<input(?=[^>]*type="text")(?=[^>]*name="pref_api_key")(?=[^>]*autocomplete="off")[^>]*>/,
    'API key is a text field and is not interpreted as a login password');
like($template_source, qr/prefs\.api_key\s*\|\s*html/, 'API key value is escaped in HTML');
unlike($template_source, qr/PLUGIN_LASTFMGUIDANCE_STATUS_AVAILABLE/, 'available status does not occupy a section');
like($template_source, qr/UNLESS provider_status\.available.*PLUGIN_LASTFMGUIDANCE_STATUS_UNAVAILABLE/s,
    'unavailable provider conditions are still reported');
like($template_source, qr/bindSection\('lastfm-guidance-defaults'\).*bindSection\('lastfm-guidance-graph-content'\)/s,
    'both settings sections can be folded');
like($template_source, qr/localStorage\.getItem\(storageKey\).*localStorage|localStorage\.setItem\(storageKey.*localStorage\.getItem\(storageKey/s,
    'folded section state is saved and restored');
like($template_source, qr/lastfm-guidance-source/, 'settings page identifies the source selector for conditional visibility');
like($template_source, qr/pref_retrieval_policy/, 'settings page owns the API-key retrieval policy');
like($template_source, qr/pref_storage_scope/, 'settings page owns graph storage scope');
like($template_source, qr/pref_artist_result_limit/, 'settings page owns the stored similar-artist limit');
like($template_source, qr/type="number"[^>]+name="pref_artist_result_limit"/,
    'stored similar-artist limit is a numeric input');
like($template_source, qr/<input(?=[^>]+name="pref_artist_result_limit")(?=[^>]+placeholder="\[%\s*'PLUGIN_LASTFMGUIDANCE_ARTIST_LIMIT_UNLIMITED'\s*\|\s*string\s*%\]")[^>]*>/,
    'empty similar-artist limit displays a localized unlimited placeholder');
unlike($template_source, qr/<select[^>]+name="pref_artist_result_limit"/,
    'stored similar-artist limit is not a fixed choice list');
like($template_source, qr/<input(?=[^>]+name="pref_data_budget_mb")(?![^>]+max=)[^>]*>/,
    'retained Last.fm data budget accepts values above 100 MB');
like($template_source, qr/lastfm-guidance-budget-warning.*last\.fm\/api\/tos.*lastfm-guidance-budget-confirm/s,
    'higher limits require a warning with a link to the terms and confirmation');
like($template_source, qr/setCustomValidity\(needsConfirmation/,
    'an unconfirmed higher limit prevents saving');
my $settings_prefs = Slim::Utils::Prefs::preferences('plugin.guidancelastfm');
Plugins::LastFmGuidance::Settings->handler(undef, { saveSettings => 1, pref_api_key_source => 'lastmix' });
is($settings_prefs->get('api_key_source'), 'lastmix', 'saving preserves the LastMix API-key source');
Plugins::LastFmGuidance::Settings->handler(undef, { saveSettings => 1, pref_api_key_source => 'provider' });
is($settings_prefs->get('api_key_source'), 'provider', 'saving can switch back to the provider API key');
Plugins::LastFmGuidance::Settings->handler(undef, { saveSettings => 1, pref_api_key_source => 'invalid' });
is($settings_prefs->get('api_key_source'), 'provider', 'invalid key-source input uses the established provider-key default');
Plugins::LastFmGuidance::Settings->handler(undef, { saveSettings => 1, pref_data_budget_mb => 250 });
is($settings_prefs->get('data_budget_mb'), 250, 'saving preserves a limit above 100 MB');
is(Plugins::LastFmGuidance::Provider::guidance_provider_defaults_v1()->{data_budget_mb}, 250,
    'the effective provider limit also preserves the higher value');
Plugins::LastFmGuidance::Settings->handler(undef, { saveSettings => 1, pref_artist_refresh_days => 30, pref_empty_artist_refresh_days => 7 });
is(Plugins::LastFmGuidance::Provider::guidance_provider_defaults_v1()->{artist_refresh_days}, 30, 'custom positive refresh interval is saved');
is(Plugins::LastFmGuidance::Provider::guidance_provider_defaults_v1()->{empty_artist_refresh_days}, 7, 'custom empty-result refresh interval is saved');
Plugins::LastFmGuidance::Settings->handler(undef, { saveSettings => 1, pref_artist_refresh_days => '', pref_empty_artist_refresh_days => '' });
is(Plugins::LastFmGuidance::Provider::guidance_provider_defaults_v1()->{artist_refresh_days}, 0, 'empty positive interval restores automatic mode');
is(Plugins::LastFmGuidance::Provider::guidance_provider_defaults_v1()->{empty_artist_refresh_days}, 0, 'empty no-result interval restores automatic mode');
like($template_source, qr/name="pref_artist_refresh_days".*name="pref_empty_artist_refresh_days"/s, 'settings page provides both refresh targets');
like($template_source, qr/lastfm-guidance-start/, 'settings page exposes an explicit full graph update action');
like($template_source, qr/lastfmguidance.*graph.*action/s,
    'settings page controls the maintenance job through the plugin JSON-RPC command');
like($template_source, qr/fetch\('\/jsonrpc\.js'/,
    'settings page sends maintenance commands to the LMS JSON-RPC endpoint');
unlike($template_source, qr/fetch\('\[%\s*jsonrpc_url\s*%\]'/,
    'settings page does not depend on an unset template URL');
like($template_source, qr/function setGraphPolling.*setInterval\(refreshGraphStatus/s,
    'settings page owns a reusable live-status polling timer');
like($template_source, qr/function refreshGraphStatus.*graphRefreshInFlight.*finally/s,
    'settings page prevents overlapping polls and releases the guard after errors');
like($template_source, qr/setGraphPolling\([^;]+\);\s*refreshGraphStatus\(\)/s,
    'settings page schedules future polls before the first status request can fail');
like($template_source, qr/data-start=.*graph_job\.started_at.*data-duration=.*graph_job\.duration/s,
    'server-rendered job timing is exposed for immediate local formatting');
like($template_source, qr/toLocaleDateString\(\).*toLocaleTimeString\(\)/s,
    'job start time follows the localized BlissMixer date and time format');
like($template_source, qr/id="lastfm-guidance-job-error"[^>]*>\[% graph_job\.error %\]/,
    'a page reload renders a recorded native-start error outside the live fields');
like($template_source, qr/lastfm-guidance-job-error.*result\.error/s,
    'settings page keeps an early native-start error visible without live fields');
unlike($template_source, qr/graph\.style\.display\s*=\s*source\.value/,
    'graph settings remain available with either source');
like($template_source, qr/lastfm-guidance-start[^\n]*disabled.*source\.value\s*!==\s*'api_key'/,
    'full library update is disabled for LastMix');
like($template_source, qr/PLUGIN_LASTFMGUIDANCE_LASTMIX_LIMIT_NOTE/,
    'LastMix result limit is explained beside the setting');
like($template_source, qr/graph_status\.retained_lastfm_size/,
    'initial graph status renders preformatted retained Last.fm data size');
is(Plugins::LastFmGuidance::Settings::_budget_full(100_000_000, 100), 1, 'usage at the configured limit is full');
is(Plugins::LastFmGuidance::Settings::_budget_full(99_999_999, 100), 0, 'usage below the limit is not labelled full');
like($template_source, qr/lastfm-guidance-storage-limit-status.*graph_status\.budget_full/s, 'initial settings display the full-store warning');
like($template_source, qr/lastfm-guidance-storage-limit-status.*result\.budget_exhausted/s, 'live settings retain a budget-stopped update reason');
like($template_source, qr/result\.graph_retained_lastfm_bytes/,
    'live graph status renders retained Last.fm data bytes');
like($template_source, qr/function formatBytes.*1000000.*MB.*1000.*kB/s,
    'byte counts are rendered with human-readable decimal units');
unlike($template_source, qr/lastfm-guidance-job-current-artist/,
    'the current artist is not repeated in a separate status row');
like($template_source, qr/graph_job\.progress\.retained_lastfm_size/,
    'initial graph job status renders preformatted live retained Last.fm data usage');
like($template_source, qr/graph_status\.database_size/,
    'initial graph status retains the separate formatted physical SQLite size');
like($template_source, qr/FOREACH control IN provider_guidance_controls.*id="lastfm-guidance-graph-section"/s,
    'offline graph controls follow the complete default guidance policy');
like($template_source, qr/UNLESS graph_job\.running \|\| graph_job\.paused/,
    'server rendering hides live job details unless maintenance is active');
like($template_source, qr/var hasJob = graphRunning \|\| paused;/,
    'live rendering hides completed job details once maintenance stops');
unlike($template_source, qr/hasJob = [^;\r\n]*result\.start/,
    'a completed job start timestamp does not keep live details visible');

done_testing;
