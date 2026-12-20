# Changelog

All notable changes to PandOrient are documented here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added

- Native Lua filter for automatic bidirectional direction in standard Pandoc text blocks and inline runs.
- First-strong, dominant, and hybrid block detection, with document and local configuration and policies for custom classes.
- Grapheme-aware segment boundaries and LTR handling for decimal expressions, math, code, and autolinks.
- Prose traversal for lists, block quotes, tables, figures, captions, notes, and citation text.

- Optional Unicode script-to-language mappings and language-only mode.
- LaTeX list-item prefixes and internal direction for eligible mixed inline code.
- Whole-block direction for native code blocks, preserving literal content and writer settings.

### Changed

- Lowered the supported Pandoc version to 3.9.
- Preserved task-list labels, gave eligible inline code independent direction, and improved terminal punctuation attachment.
