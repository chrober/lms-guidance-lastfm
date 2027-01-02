use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use File::Spec::Functions qw(catfile);
use lib '.';
BEGIN {
    package Proc::Background;
    sub new {
        my ($class, $options, $perl, $runner, $output, $error, $program, @args) = @_;
        open my $fh, '>:raw', $output or die $!;
        print {$fh} '{"schema_version":1,"artists":[{"index":0,"direct":null}]}';
        close $fh;
        return bless {}, $class;
    }
    sub alive { 0 }
    $INC{'Proc/Background.pm'} = __FILE__;
    package Slim::Utils::Timers;
    sub setTimer { die 'completed process should not schedule a timer' }
    $INC{'Slim/Utils/Timers.pm'} = __FILE__;
}
require 'LastFmGuidance/LastMixCache.pm';
my $dir = tempdir(CLEANUP=>1);
my $graph = catfile($dir, 'graph.sqlite');
open my $fh, '>', $graph or die $!; close $fh;
my ($calls, $result) = (0, undef);
Plugins::LastFmGuidance::LastMixCache::read_async('native-program', $graph, $dir, [{name=>'Test'}], sub {
    $calls++; $result = shift;
});
is($calls, 1, 'a completed background read calls back once');
is($result->[0]{index}, 0, 'versioned child output is decoded');
opendir my $dh, $dir or die $!;
my @left = grep { /^lastmix-cache-/ } readdir $dh;
closedir $dh;
is_deeply(\@left, [], 'worker files and private directory are cleaned');
$calls = 0;
my $error = eval {
    Plugins::LastFmGuidance::LastMixCache::read_async('native-program', $graph, $dir, [{name=>'Test'}], sub {
        $calls++; die "consumer error\n";
    });
    '';
} || $@;
like($error, qr/consumer error/, 'consumer errors propagate');
is($calls, 1, 'consumer errors never trigger a second callback');
done_testing;
