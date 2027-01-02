use strict;
use warnings;
use Test::More;
use lib '.';
require './LastFmGuidance/LastMixCache.pm';

my $now = 2_000_000_000;
my $cached = { direct => { source => 'api_key', validated_at => $now - 100, expires_at => $now + 100,
    requested_limit => 100, actual_result_count => 2, empty => 0,
    results => [{ name => 'One' }, { name => 'Two' }] },
    lastmix => { observed_at_ms => ($now - 500) * 1000, requested_limit => 25,
        results => [{ name => 'LastMix result' }] } };
my $selected = Plugins::LastFmGuidance::LastMixCache::select($cached, {artist_result_limit => 25}, $now);
is($selected->{source}, 'api_key', 'fresh direct evidence is usable without a LastMix lookup');
is(scalar @{$selected->{results}}, 2, 'direct results are preserved');
$selected = Plugins::LastFmGuidance::LastMixCache::select($cached, {artist_result_limit => 1}, $now);
is(scalar @{$selected->{results}}, 1, 'configured result limit also bounds cached evidence');
$cached->{direct}{expires_at} = $now - 1;
$selected = Plugins::LastFmGuidance::LastMixCache::select($cached, {artist_result_limit => 25}, $now);
is($selected->{source}, 'lastmix', 'fresh LastMix observation beats stale direct evidence');
$cached->{lastmix}{observed_at_ms} = ($now - 31 * 86400) * 1000;
$selected = Plugins::LastFmGuidance::LastMixCache::select($cached, {artist_result_limit => 25}, $now);
ok(!$selected->{fresh}, 'stale observations are identified for an online refresh');
$selected = Plugins::LastFmGuidance::LastMixCache::select($cached, {artist_result_limit => 25, artist_refresh_days => 60}, $now);
ok($selected->{fresh}, 'configured refresh interval controls LastMix receipt age');
$cached->{direct}{empty} = 1;
$cached->{direct}{results} = [];
$cached->{direct}{expires_at} = $now + 1;
$selected = Plugins::LastFmGuidance::LastMixCache::select($cached, {artist_result_limit => 25}, $now);
ok($selected->{fresh} && $selected->{empty}, 'explicit empty direct observations are valid cache hits');
my $unknown = Plugins::LastFmGuidance::LastMixCache::select({lastmix => { observed_at_ms => $now*1000,
    requested_limit => 25, results => [] }}, {}, $now);
ok(!defined $unknown, 'empty archived LastMix edges are not guessed to be a negative response');
my $negative = Plugins::LastFmGuidance::LastMixCache::select({lastmix => { observed_at_ms => ($now - 8*86400)*1000,
    requested_limit => 25, empty => 1, results => [] }}, {}, $now);
ok($negative->{empty} && !$negative->{fresh}, 'validated negative LastMix result defaults to a seven-day retry');
$negative = Plugins::LastFmGuidance::LastMixCache::select({lastmix => { observed_at_ms => ($now - 8*86400)*1000,
    requested_limit => 25, empty => 1, results => [] }}, {empty_artist_refresh_days=>9}, $now);
ok($negative->{fresh}, 'configured negative-result retry interval applies to LastMix');
done_testing;
