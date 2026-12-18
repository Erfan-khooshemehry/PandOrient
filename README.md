# PandOrient

PandOrient is a Lua filter that annotates the standard Pandoc AST with text direction. It preserves text in logical order and leaves existing direction attributes, formatting and protected content intact.

## Run

Use a Lua-enabled build of Pandoc 3.14 or later. Keep `pandorient.lua` and its sibling `pandorient/` directory together. Pandoc supplies the Lua runtime.

Save this as `example.md`.

~~~markdown
---
pandorient:
  detection:
    strategy: hybrid
    hybrid-threshold: 0.60
---

این یک نمونه از نگارش فارسی است (release notes).
~~~

Run from the directory containing the filter.

~~~sh
pandoc --lua-filter=pandorient.lua -f markdown -t html5 example.md
~~~

The HTML includes an RTL paragraph container and an LTR span for `(release notes)`. Use `-t json` to inspect Pandoc's annotated AST. Writers vary in how they render native `dir` attributes. If you use citation processing, put `--citeproc` before `--lua-filter=pandorient.lua`. Apply the filter after other filters whose generated prose should be oriented. [Pandoc filter order](https://pandoc.org/MANUAL.html#option--filter) · [Pandoc direction attributes](https://pandoc.org/MANUAL.html#variables-for-languages)

## Configure

The filter runs when loaded. Set `pandorient.enabled: false` in document YAML to leave that document untouched.

~~~yaml
pandorient:
  enabled: true
  detection:
    strategy: hybrid
    hybrid-threshold: 0.60
  unknown-class: opaque
  classes:
    mathplot:
      mode: opaque
    custom-note:
      mode: transparent
~~~

| Block strategy | Rule |
| --- | --- |
| `first-strong` | Use the first eligible strong letter. |
| `dominant` | Use the most frequent direction among eligible strong letters. Break ties by first strong. |
| `hybrid` | Use first strong unless the opposite share strictly exceeds the threshold. |

Hybrid accepts thresholds from `0.50` to `1.00` inclusive. A block without eligible strong text inherits a known enclosing direction when available. Inline scopes always use first strong. Numbers, code, math, and protected payloads do not vote in block detection.

Use ordinary Pandoc Markdown attributes for local policies.

~~~markdown
::: {bidi-strategy=first-strong}
The detection setting applies to prose blocks inside this Div.
:::

[متن اینجا]{dir=rtl}
[Opaque custom material]{.widget}
[Eligible custom prose]{.widget bidi-mode=transparent}
~~~

The policy presets are `auto`, `opaque`, `transparent`, `literal`, `ltr`, and `rtl`. Registered classes accept `mode` and the detailed fields below. Use their `bidi-` equivalents as local attributes. An existing native `dir` value retains priority.

| Policy field | Values |
| --- | --- |
| `direction` | `auto`, `ltr`, `rtl`, `inherit`, `preserve` |
| `traversal` | `all`, `none`, `selective` |
| `content-role` | `prose`, `container`, `literal`, `layout`, `mixed` |
| `strategy` | `first-strong`, `dominant`, `hybrid` |
| `hybrid-threshold` | Decimal from `0.50` to `1.00` |

Unknown classes on Divs and Spans are opaque by default. Register a class, opt in on the individual wrapper, or set `unknown-class: transparent`. Traversal proceeds through supported prose fields such as captions, table cells, and note bodies while preserving payloads such as image targets, code, raw data, and citation records. Invalid recognized settings report the field and stop conversion.

## Text handling

The filter keeps combining marks and other grapheme components with their original text. It recognizes Unicode decimal digits, signs, decimal and grouping separators, percentage suffixes, and simple arithmetic between complete numbers. Use Pandoc Math or an explicit `dir` span for expressions whose meaning depends on syntax outside that grammar. Text units containing raw inline markup or authored Unicode bidi controls are preserved to avoid crossing boundaries the AST cannot express reliably.

Unicode 17.0.0 data ships with the filter. [Unicode data](https://www.unicode.org/Public/17.0.0/ucd/) · [Unicode data license](UNICODE-LICENSE.txt)
