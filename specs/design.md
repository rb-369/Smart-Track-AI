# Visual Design System — Smart-Track-AI (Crisp Editorial Fintech)

## 1. Aesthetic Direction
- **Tone:** Crisp Editorial Fintech — calm, high-trust, typographically sharp, zero neon clutter or generic gradient slop.
- **Themes:** Warm Stone Light (default) & Obsidian Dark.
- **Typography:**
  - Primary UI: `Plus Jakarta Sans` (or `Inter` fallback).
  - Numerals / Currency / Dates: `JetBrains Mono` or font-feature `tabular-nums` on all numbers so columns align cleanly.

## 2. Color Tokens
| Token | Light (Warm Stone) | Dark (Obsidian) | Usage |
|---|---|---|---|
| `bg.canvas` | `#F7F6F2` | `#0D0F12` | App/page background |
| `bg.surface` | `#FFFFFF` | `#16191E` | Cards, sheets, panels |
| `bg.subtle` | `#EFECE6` | `#1E2229` | Chips, input fills, table headers |
| `border.subtle` | `#E4E0D8` | `#262B33` | 1px hairlines |
| `text.primary` | `#111315` | `#F2F4F7` | Headings, primary amounts |
| `text.secondary` | `#5C636A` | `#8E959E` | Subtitles, metadata, timestamps |
| `accent.primary` | `#2B4C7E` | `#5B8DEF` | Primary CTAs, active nav, AI badge |
| `semantic.credit` | `#0F8A5F` | `#22C58B` | Credits, under-budget pace |
| `semantic.warning` | `#B45309` | `#F59E0B` | `needs_context` badge, anomalies |
| `semantic.debit` | `#B91C1C` | `#F87171` | Debit spikes, alerts |

## 3. Layout & Spacing
- 4px base grid (`8, 12, 16, 24, 32`).
- Cards use `12px`–`16px` radius, `1px` `border.subtle`, zero heavy drop shadows.
- **Mobile Navigation (Flutter):** 4-tab bottom bar — `Overview`, `Inbox` (with `needs_context` count badge), `Transactions`, `Insights` (AI & Subscriptions).
- **Web Navigation (Next.js):** Left rail (`Overview`, `Transactions`, `Subscriptions`, `Accounts`, `AI Insights`) + responsive main canvas (`max-width: 1280px`).

## 4. Key Component Contracts
- **Transaction Row:** Left category icon/monogram, merchant name + timestamp + account pill (`IOB •52`), right tabular amount (`-₹100.00`), subtle amber dot if `needs_context`.
- **Inbox Context Card:** Shows parsed SMS summary, suggested category chip, 1-tap quick tags, note input, and `Save Context` action.
- **AI Insight Card:** Editorial callout with `Grounded in N transactions` footer and clickable transaction citation pills.
