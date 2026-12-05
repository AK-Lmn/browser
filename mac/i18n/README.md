# Interface languages

Each language is one flat JSON file (`<code>.json`) with `{named}` placeholders and a `_meta` block (code, name, native, rtl, tier, caps).
Missing keys fall back to English per key. `bun mac/i18n/check.ts` validates placeholders and reports coverage; `build.sh` runs it and copies the files into the app.

Honest scope: en is authored and has 596 keys. The other 99 catalogs are machine-translated by Claude and unreviewed, and they are marked `tier: machine` in the picker. Most have 467 of the 596 keys. de, uk, ja, ar, hi and zh-Hans have 472, because they also translate the 5 on-device strings (`lang.translate_*`). A missing key falls back to English on its own.
No 500-language promise: machine translation of UI strings at that scale cannot be checked. The six `greetings*.json` files hold 539 entries, which make 251 unique greetings (some are multi-word) for the picker. `greetings.json` holds 103 of them, and most of its entries are unchecked by a native speaker.
Add a language: copy en.json, translate, set `_meta`, add a greetings entry. Force a language: `BROWSER_LANG=<code>`; demo: `BROWSER_DEMO=language`.
