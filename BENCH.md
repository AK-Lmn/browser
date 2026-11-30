# Benchmark: cold-cache load time (ms, lower is better)

webkit = plain WebKit, webkit+block = with tracker blocking, bun = Bun reader (HTML only, no JS/CSS). `-` = failed.

| URL | webkit | webkit+block | bun |
|---|---|---|---|
| https://example.com/ | 282 | 166 | 148 |
| https://news.ycombinator.com/ | 1403 | 1374 | 1377 |
| https://en.wikipedia.org/wiki/WebKit | 460 | 337 | 738 |
| https://search.flisk.si/ | 460 | 420 | 309 |
| https://www.bbc.com/news | 854 | 552 | 275 |
| https://edition.cnn.com/ | 1898 | 1671 | 359 |
| https://www.theverge.com/ | 1587 | 441 | 1013 |
| **average** | 992 | 708 | 602 |
