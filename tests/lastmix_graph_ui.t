use strict;
use warnings;
use Test::More;
plan skip_all => 'Node.js is required' unless system('node', '--version') == 0;
plan tests => 1;
is(system('node', 'tests/lastmix_graph_ui.js'), 0, 'LastMix graph controls behave consistently');
