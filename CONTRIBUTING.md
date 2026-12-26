# Contributing to Barc

PRs are welcome, including small fixes. Use a disposable macOS account and local pages. The engine is experimental. Never attach a real profile, history database, credentials or private screenshots.

## A good first change

1. Pick one observable difference in [feature coverage](Parity.md). For example, isolate one missing keyboard action or a layout difference in a split. For engine work, reduce the behavior to a tiny local HTML page. Describe what should happen and what happened instead.
2. Build from the [setup guide](Docs/Guide.md). Exercise the smallest relevant group first. For Peek, run `python3 Tests/verify.py --groups peek links` after checking out the pinned Pi fixtures. Make the test fail before changing the implementation.
3. Keep browser policy and state transitions in `Core/`, native interaction in `Mac/`, page modules in `Resources/` and renderer changes in [Engine](Engine/README.md). Add a numbered patch for a change to upstream Blood Browser. Add new Blood packages in `Engine/local/`. Keep regenerated sources and binaries out of commits.
4. Repeat the check and its closest neighbor. For UI changes include before and after captures made with synthetic data. For performance work report the workload, hardware, versions, sample count and regressions. Never trade correctness for a benchmark.
5. Open a PR with the symptom, change, commands run and remaining limits. Keep the app and test suite free of Chromium, CEF and fallback web views. A passing local check covers that interaction only.

Contributions to Barc are under the [MIT license](LICENSE). Preserve the original notices on borrowed code and include a source and license for new dependencies.

## Sensitive reports

Please avoid filing a public issue with private data or exploit details. Use GitHub’s **Security → Report a vulnerability** for a private report when available. Ordinary compatibility bugs with synthetic reproductions belong in Issues.
