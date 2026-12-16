# Publishing zuraffa_html_to_markdown_ffi

This package is published to pub.dev under the zuraffa.com publisher.

## No local development override

The package resolves `zuraffa_core` from pub.dev; there is no
`dependency_overrides:` block to remove before publishing and nothing to
restore afterwards.

## Steps

1. Bump `version:` in `pubspec.yaml` and move the `zuraffa_core` constraint to
   the matching `^<version>` (the fleet is lockstep).
2. Add the release entry to `CHANGELOG.md`.
3. `dart pub get`
4. `dart format --set-exit-if-changed . && dart analyze && dart test -j 2`
5. `dart run api_summary --check --allow-non-public-types` (regenerate the
   golden with `dart run api_summary --write` when the public surface changed).
6. `dart pub publish --dry-run` — must report no errors.
7. `dart pub publish`

---

**Mono version policy:** every package in the zuraffa fleet shares one version number. Bump the whole fleet with `../zuraffa/scripts/update_fleet.sh <version>`. Whenever a version is updated, the install guide in this repo's README.md MUST be updated to that release version in the same change — no old version constraints may linger in README install snippets. Dependency constraints on `zuraffa` itself must move to `^<version>` in the same bump.
