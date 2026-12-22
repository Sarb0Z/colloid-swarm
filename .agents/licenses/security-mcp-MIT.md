# MuhammadAjeelk/security-mcp

The files below carry text and rules from
https://github.com/MuhammadAjeelk/security-mcp (commit
`c571b1f0abf417be4c2ac412acf61d481720d2d1`, v0.10.0) by Muhammad Ajeel, under
the MIT License below.

| Local file | Carried material | Upstream path |
| --- | --- | --- |
| `skills/dynamic-security-scan/references/attack-classes.md` | The 46 security prompts and the signals of their heuristics | `src/core/prompt-engine/prompts/**` |
| `skills/dynamic-security-scan/templates/*.yaml` except the two below | The 38 detection templates | `templates/**` |
| `skills/dynamic-security-scan/templates/common-paths.yaml`, `logout-path.yaml` | The list of common paths | `wordlists/common-paths.txt` |

Differences from the source: the prompts are sections of one reference file, and
their coverage notes point to the skill's account comparison; the templates are
converted to Nuclei's format, with ids that start `scaffold-`, and judge the
page at the end of same-host redirects; the Flask check matches `PIN: ` only in
capitals; the backup-file, Next.js and common-path checks ignore a site that
answers every path with one page; `/logout` has a template of its own, since it
ends the session a scan carries. No upstream program code is carried.

## License

```text
MIT License

Copyright (c) 2026 Muhammad Ajeel

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
