# LastMix compatibility monitoring

The provider calls the internal LastMix Perl interface, which is not guaranteed stable. The dedicated workflow checks both a baseline commit and current upstream `master`, weekly (Mondays at 05:23 UTC), on relevant PRs/pushes, and manually. It does not modify LastMix or make live Last.fm requests.

The contract tests load real upstream `LFM.pm`, exercise the provider, stub only LMS services/HTTP, and run in a network namespace with dummy credentials. They test callback delivery, MBID/name fallback, response shape, key selection, evidence generation and errors. The test remains outside the normal release suite, which has no upstream dependency.

For local execution with Perl JSON::XS and URI installed, clone LastMix under a directory named `Plugins/LastMix`, then run:

```sh
LASTMIX_LIB=/path/to/parent-of-Plugins perl tests/compat/lastmix.t
```

The CI network namespace additionally prevents live network access. The baseline is the LastMix commit inspected when introducing these checks; update it only after review and successful testing. A failing current-upstream job with a passing baseline suggests upstream drift; both failing may indicate a local regression or test infrastructure problem. Review the SHA and TAP output in the job summary. Scheduled failures create or update one issue, closed on a later successful scheduled check. No automatic upstream code changes or compatibility workarounds are applied.

At runtime the provider verifies that LastMix is enabled, loads the LFM module and checks both methods using `can()`. Missing methods cause an unavailable result, not a silent fallback. This does not guarantee that an existing method retains its behaviour.
