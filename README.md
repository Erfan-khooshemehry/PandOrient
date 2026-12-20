# PandOrient

PandOrient is a Lua filter that annotates the standard Pandoc AST with text direction and optional language information. It preserves text in logical order and leaves existing direction attributes, formatting and protected content intact.

## Run

Use a Lua-enabled build of Pandoc 3.9 or later. Keep `pandorient.lua` and its sibling `pandorient/` directory together. Pandoc supplies the Lua runtime.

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

Hybrid accepts thresholds from `0.50` to `1.00` inclusive. A block without eligible strong text inherits a known enclosing direction when available. Inline scopes always use first strong. Numbers, inline code, math, and protected payloads do not vote in prose direction detection.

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

## Language annotation

Language inference is off by default. Map Unicode writing systems to the language tags you want Pandoc to use. The mappings are preferences. Both Persian and Arabic, for example, can use Arabic script.

~~~yaml
pandorient:
  language:
    enabled: true
    scripts:
      Arabic: fa
      Latin: en
      Hebrew: he
      Cyrillic: ru
~~~

Use `pandorient.direction.enabled: false` for language-only output. Document `lang` supplies the default language. A native `lang` attribute on a body element governs its subtree unless another explicit language is nested inside it. Body annotations use native `lang` and `dir` independently, including adjacent runs such as English and Russian that share a direction. [Pandoc language attributes](https://pandoc.org/MANUAL.html#language-variables)

## Code and LaTeX

Each eligible inline code object has its own LTR direction. Explicit author direction takes precedence. For LaTeX and Beamer, mixed inline code uses directional groups over the original text slices when the writer mode supports them. Incompatible modes such as idiomatic listings retain native inline code rendering and receive a diagnostic.

A fenced code block uses the configured block strategy to select one direction for the entire block. PandOrient keeps the original Pandoc CodeBlock, its attributes, and every source byte. Pandoc still handles syntax highlighting, line numbering, and verbatim output. The filter applies direction at the block boundary.

PandOrient inserts a zero-width non-joiner at the beginning of each eligible list-item body in LaTeX, Beamer, and when the target is unavailable. Task-list checkboxes remain part of the label. Other writers use their ordinary list bodies.

For PDF, use fonts that cover the scripts in the document and a Unicode LaTeX template that defines the direction commands Pandoc emits. The tested LuaLaTeX template supplied them. On the tested XeLaTeX setup, an author-provided `\usepackage{bidi}` in `header-includes` supplied them. [Pandoc PDF conversion](https://pandoc.org/MANUAL.html#creating-a-pdf) · [LaTeX bidi package](https://ctan.org/pkg/bidi)

## Text handling

The filter keeps combining marks with their original graphemes and attaches contiguous terminal symbols such as the plus signs in `C++` to their text group. It recognizes Unicode decimal digits, signs, decimal and grouping separators, percentage suffixes, and simple arithmetic between complete numbers. Use Pandoc Math or an explicit `dir` span for expressions whose meaning depends on syntax outside that grammar. Text units containing raw inline markup or authored Unicode bidi controls are preserved to avoid crossing boundaries the AST cannot express reliably.

Unicode 17.0.0 data ships with the filter. [Unicode data](https://www.unicode.org/Public/17.0.0/ucd/) · [Unicode data license](UNICODE-LICENSE.txt)
