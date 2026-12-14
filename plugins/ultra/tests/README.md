# ultra tests

`bash plugins/ultra/tests/run.sh` checks the plugin without a model call:

- shape and size: the skill folder layout, the 600-line cap on all skill text (the generated `_mb/` kit not counted), portable frontmatter, no CLI or vendor names outside `references/hosts/`, links;
- settings: the vendored resolver in a temporary git folder with a temporary user folder (defaults, a module switched off, a saved fast model, a schema refusal, a disabled plugin);
- levels: worker counts and debate per level read from the level table, the size cap;
- text checks for the requirement IDs the verification map marks as text-only.

The requirement-to-verification map and the live checks are added before the 2.0.0 release.
