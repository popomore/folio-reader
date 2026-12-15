# Semantic release

Stable promotions reuse successful official `main` push CI for the exact source; the `release` branch does not repeat those tests. Stable releases keep the retained-plan, Developer ID/notarization, signed-update and byte-identical recovery flow. Shared Apple configuration, installation-token handling, plan verification, artifact verification and channel-note recovery are imported from the public `popomore/github-actions` dependency pinned in the npm lockfile.

The Folio assets manifest explicitly selects `flow: channels`. Automatic stable tagging is disabled in this planner because the existing stable promotion workflow owns that decision. New preview records carry the manifest type. Historical timestamp annotations without a type remain readable against their original manifests.

Preview version decisions also use semantic-release and Conventional Commits. Existing installed preview clients discover timestamp tags, so an explicit compatibility adapter projects the semantic plan to that tag/asset format. The immutable annotated tag retains its canonical `semantic_tag` and `semantic_version`, source/manifest identity and notes. Future planning reconstructs these references only in an isolated Git mirror. No second version generator or manually maintained base version decides the release.

After main CI passes, the same run records the preview with its short-lived workflow token and calls the macOS workflow directly. The original annotated plan is checked against the tested source and plan digest before signing. Preview tags do not trigger another run. Manual dispatch only verifies packages. Stable routing, signing identities, bundle build numbering, updater keys, immutable assets and retry checkpoints remain product-specific. Public consumers do not reference private Meta actions or workflows.

This PR does not publish, merge, alter signing credentials, replace an installed application, or prove a real installed-client upgrade.
