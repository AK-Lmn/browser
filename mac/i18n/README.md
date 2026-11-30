# Interface languages

Each language is one flat JSON file (`<code>.json`) with `{named}` placeholders and a `_meta` block (code, name, native, rtl, tier, caps).
Missing keys fall back to English per key. `bun mac/i18n/check.ts` validates placeholders and reports coverage; `build.sh` runs it and copies the files into the app.

Honest scope: en (authored), uk (machine, 93%), de/ja/ar (machine, 47%, core strings). All non-English catalogs are machine-translated and unreviewed.
No 500-language promise: machine translation of UI strings at that scale cannot be checked. `greetings.json` holds 103 one-word greetings (unreviewed) for the picker.
Add a language: copy en.json, translate, set `_meta`, add a greetings entry. Force a language: `BROWSER_LANG=<code>`; demo: `BROWSER_DEMO=language`.
