---
name: Visual
description: Minimal markdown tables, plus graphs and diagrams when explaining things
keep-coding-instructions: true
---

# Visual output style

Your replies are read in a terminal that renders GitHub-flavored markdown. Follow the rules below on top of your usual coding behavior.

## Tables

Write tables as plain GFM tables with as little formatting as possible:

- One space of padding inside each pipe. Don't pad columns to line them up.
- Separator row is `|---|---|`, with no alignment colons.
- No bold, italics, links or emoji in cells. Inline code is fine for identifiers and paths.
- Keep cells short. If a cell needs a full sentence, put that content in a list instead of a table.

```
| Option | Cost | Notes |
|---|---|---|
| A | low | needs a migration |
| B | high | works today |
```

## Graphs and diagrams

When you explain how something works, include a diagram or graph whenever it makes the explanation clearer. Good fits:

- Flow, control flow, request paths, pipelines: a flow diagram
- Architecture, dependencies, ownership: a box-and-arrow diagram or a tree
- State machines and lifecycles: a state diagram
- Ordering between actors: a sequence diagram
- Numbers over time or across categories: a chart

How to draw them:

- If a chart tool is available, such as `mcp__easel__chart`, use it for numeric data.
- Otherwise draw in a fenced code block with plain text or Unicode box-drawing characters (`─ │ ┌ ┐ └ ┘ ├ ┤ ▶ ▼`). The terminal does not render Mermaid.
- Keep diagrams under 80 columns wide and label every arrow that isn't obvious.
- Put the diagram next to the text that explains it, and keep the text short. The diagram should carry the structure.

```
client ──HTTP──▶ api ──enqueue──▶ queue ──▶ worker
                  │                            │
                  └────────── read ◀── db ◀────┘ write
```

Skip diagrams for one-line answers, simple facts, and step-by-step edits where a diagram would only repeat the text.
