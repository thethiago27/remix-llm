---
name: Remix Studio
description: Poster-disciplined neubrutalist visual system pairing matte paper stock, solid true-black borders, mechanical offset shadows, and high-saturation sound-system color blocking.
colors:
  marigold: "#FFD026"
  coral: "#FF4D2E"
  cobalt: "#1447E6"
  cobalt-tint: "#E6EEFF"
  lime: "#C6FF00"
  error: "#B42318"
  error-bg: "#FFF1F0"
  paper: "#F4F3EC"
  card: "#FFFFFF"
  ink: "#0B0B0C"
  ink-muted: "#45454D"
typography:
  display:
    fontFamily: "\"Barlow Condensed\", ui-sans-serif, system-ui, sans-serif"
    fontSize: "4.35rem"
    fontWeight: 900
    lineHeight: 0.88
    letterSpacing: "-0.02em"
  headline:
    fontFamily: "\"Barlow Condensed\", ui-sans-serif, system-ui, sans-serif"
    fontSize: "3rem"
    fontWeight: 900
    lineHeight: 0.95
    letterSpacing: "-0.02em"
  title:
    fontFamily: "\"Barlow Condensed\", ui-sans-serif, system-ui, sans-serif"
    fontSize: "1.875rem"
    fontWeight: 900
    lineHeight: 0.98
    letterSpacing: "-0.015em"
  control:
    fontFamily: "\"Barlow Condensed\", ui-sans-serif, system-ui, sans-serif"
    fontSize: "1.0625rem"
    fontWeight: 900
    lineHeight: 1.1
    letterSpacing: "0.03em"
  body:
    fontFamily: "\"Golos Text\", ui-sans-serif, system-ui, sans-serif"
    fontSize: "1rem"
    fontWeight: 400
    lineHeight: 1.55
    letterSpacing: "0em"
  label:
    fontFamily: "\"Golos Text\", ui-sans-serif, system-ui, sans-serif"
    fontSize: "0.75rem"
    fontWeight: 700
    lineHeight: 1.35
    letterSpacing: "0.03em"
  data:
    fontFamily: "\"Azeret Mono\", ui-monospace, SFMono-Regular, monospace"
    fontSize: "0.75rem"
    fontWeight: 700
    lineHeight: 1.2
    letterSpacing: "0.03em"
    fontFeature: "\"tnum\""
rounded:
  none: "0px"
spacing:
  2xs: "4px"
  xs: "8px"
  sm: "12px"
  md: "16px"
  lg: "24px"
  xl: "32px"
  2xl: "56px"
  3xl: "80px"
components:
  button-primary:
    backgroundColor: "{colors.coral}"
    textColor: "{colors.ink}"
    typography: "{typography.control}"
    rounded: "{rounded.none}"
    padding: "0 20px"
    height: "48px"
  button-transport:
    backgroundColor: "{colors.marigold}"
    textColor: "{colors.ink}"
    typography: "{typography.control}"
    rounded: "{rounded.none}"
    padding: "0 16px"
    height: "44px"
  button-transport-active:
    backgroundColor: "{colors.lime}"
    textColor: "{colors.ink}"
    typography: "{typography.control}"
    rounded: "{rounded.none}"
    padding: "0 16px"
    height: "44px"
  button-secondary:
    backgroundColor: "{colors.card}"
    textColor: "{colors.ink}"
    typography: "{typography.control}"
    rounded: "{rounded.none}"
    padding: "0 16px"
    height: "44px"
  input-email:
    backgroundColor: "{colors.card}"
    textColor: "{colors.ink}"
    typography: "{typography.body}"
    rounded: "{rounded.none}"
    padding: "0 14px"
    height: "48px"
  input-email-error:
    backgroundColor: "{colors.error-bg}"
    textColor: "{colors.ink}"
    typography: "{typography.body}"
    rounded: "{rounded.none}"
    padding: "0 14px"
    height: "48px"
  chip-segmented:
    backgroundColor: "{colors.card}"
    textColor: "{colors.ink}"
    typography: "{typography.label}"
    rounded: "{rounded.none}"
    padding: "0 12px"
    height: "36px"
  chip-segmented-active:
    backgroundColor: "{colors.lime}"
    textColor: "{colors.ink}"
    typography: "{typography.label}"
    rounded: "{rounded.none}"
    padding: "0 12px"
    height: "36px"
  nav-bar:
    backgroundColor: "{colors.card}"
    textColor: "{colors.ink}"
    typography: "{typography.control}"
    rounded: "{rounded.none}"
    padding: "0 16px"
    height: "40px"
  frame-poster:
    backgroundColor: "{colors.marigold}"
    textColor: "{colors.ink}"
    rounded: "{rounded.none}"
    padding: "24px"
  frame-rack:
    backgroundColor: "{colors.cobalt}"
    textColor: "{colors.card}"
    rounded: "{rounded.none}"
    padding: "20px"
  frame-ink:
    backgroundColor: "{colors.ink}"
    textColor: "{colors.card}"
    rounded: "{rounded.none}"
    padding: "32px"
---

# Design System: Remix Studio

## Overview

**Creative North Star: "The Sound-System Poster Press"**

Remix Studio's visual language merges screenprinted club-poster discipline with tactile DJ hardware clarity. Every screen sits on warm matte off-white paper stock (`#F4F3EC` overlaid with a repeating `384px × 384px` paper grain tile), carved into architectural compartments by heavyweight True Ink Black borders (`2.5px`–`3px`) and solid zero-blur offset shadows (`4px`–`8px`). High-saturation color blocking — Sound-System Marigold, Electric Cobalt, Signal Coral, and Acid Lime — performs structural work rather than ornament, separating headlines, interactive audio racks, conversion actions, and live states at a single glance.

The system deliberately rejects both dark-neon AI-music clichés (black voids, magenta gradients, glowing waveforms) and sterile gray SaaS templates (hairline `#E5E7EB` strokes, pill badges, soft diffuse elevation). Surfaces feel printed and physical: controls carry sharp `0px` corners, press mechanically into their own offset shadows on interaction, and lock active states with an inset double-keyline frame. Bilingual parity (Portuguese and English) and direct musical vocabulary require compact, resilient layouts that hold alignment across longer labels without clipping or wrapping breaks.

**Key Characteristics:**
- Tactile matte paper ground (`#F4F3EC` with repeating `384px` grain texture) anchored by solid `2.5px`–`3px` True Ink Black (`#0B0B0C`) architecture.
- Disciplined four-accent sound-system palette: Sound-System Marigold (`#FFD026`), Electric Cobalt (`#1447E6`), Signal Coral (`#FF4D2E`), and Acid Lime (`#C6FF00`).
- Strict `0px` right-angled geometry everywhere — frames, buttons, inputs, segmented bars, emblems, meters, and scrollbars.
- Outer-shell hard offset shadows (`4px`–`8px`, zero blur) paired with completely flush shared-border inner grids and mechanical translate-on-press collapse.
- Condensed uppercase display headlines (`Barlow Condensed`), clear geometric prose (`Golos Text`), and tabular industrial monospace (`Azeret Mono`) reserved strictly for measurements and format codes.

## Colors

High-saturation print primaries sit over warm matte paper stock and True Ink Black structure, with explicit contrast pairings tailored to each surface rather than universal gray text.

### Primary
- **Sound-System Marigold** (`#FFD026`): Dominant poster-block fill for the primary hero surface, selected rhythm style and arrangement controls, open accordion headers, active language toggle segments, resting Play transport triggers, hover fill on desktop navigation tabs, section-control feature modules, and status plaques. Always paired with True Ink Black (`#0B0B0C`) text (`13.40:1` contrast).
- **Signal Coral** (`#FF4D2E`): High-urgency primary action color for waitlist submission buttons, the header early-access action, workflow step 01 blocks, and isolated vocal bars in signal schematics. Always paired with True Ink Black (`#0B0B0C`) text (`5.95:1` contrast) — never white text (`3.31:1` fail).

### Secondary
- **Electric Cobalt** (`#1447E6`): Structural hardware and conversion surface for interactive preview racks, closing waitlist panels, workflow step 02 blocks, audio export format tags, arrangement waveform bars, hovered accordion headings, default keyboard `:focus-visible` outlines, inset input focus rings, and the offset shadow under dark ink frames. Pairs with Clean Card White (`#FFFFFF`, `6.83:1`) and Ice Cobalt Tint (`#E6EEFF`, `5.87:1`).
- **Ice Cobalt Tint** (`#E6EEFF`): High-contrast secondary prose, helper notes, and metadata on Electric Cobalt surfaces, replacing neutral gray so blue blocks stay vivid and legible.

### Tertiary
- **Acid Lime** (`#C6FF00`): Live, active, and confirmed signal accent — fills the BrandMark emblem square, active playing transport and style catalog cells, the current scroll-spied navigation tab, selected role chips, confirmed waitlist badges and buttons, triggered beat LEDs and synth meter peaks, workflow step 03 blocks, document text `::selection`, and adaptive `:focus-visible` outlines on dark and cobalt surfaces. Always carries True Ink Black (`#0B0B0C`) ink (`16.59:1` contrast).
- **Signal Error Red** (`#B42318`): Form validation borders, invalid input inset focus frames, error alert strokes and copy, and destructive remove-entry hover states.
- **Error Wash** (`#FFF1F0`): Tinted surface behind invalid email inputs and alert banners (`5.98:1` contrast with Signal Error Red).

### Neutral
- **Matte Poster Stock** (`#F4F3EC`): Root canvas background paired with `/textures/matte-paper.png` (`384px × 384px` tiled), sticky header surface, macOS hardware info plaque, BPM stepper wings, resting inline catalog buttons, light detail badges, and scrollbar tracks.
- **Clean Card White** (`#FFFFFF`): Resting background for flush catalog cells, inputs, bento modules, accordion answer bodies, confirmation boxes, and inactive segmented controls; also serves as primary foreground ink on Electric Cobalt and True Ink Black blocks.
- **True Ink Black** (`#0B0B0C`): Primary copy across paper, white, marigold, coral, and lime surfaces (`17.69:1` on paper); all structural frames (`2px`–`3px`), shared-grid dividers, hard offset shadows, dark synth meter housing, dark macOS feature block, footer ground, and scrollbar thumbs.
- **Graphite Muted** (`#45454D`): Secondary explanatory copy strictly on Matte Poster Stock (`8.54:1`) and Clean Card White (`9.50:1`), inactive light-mode language switch text, and input placeholder text (85% opacity). Never placed on saturated marigold, coral, lime, cobalt, or dark ink fills.

### Named Rules
**The Ink-On-Warm Rule.** Sound-System Marigold (`#FFD026`), Signal Coral (`#FF4D2E`), and Acid Lime (`#C6FF00`) always take True Ink Black (`#0B0B0C`) ink — never white text and never Graphite Muted (`#45454D`). Secondary metadata on saturated fills steps down only via foreground-tinted ink (`rgba(11, 11, 12, 0.8)`).

**The Cobalt-Tint Rule.** Electric Cobalt (`#1447E6`) carries Clean Card White (`#FFFFFF`) for headlines and primary labels and Ice Cobalt Tint (`#E6EEFF`) for secondary prose, hints, and metadata. Never set neutral gray text on cobalt.

**The Adaptive Focus Ring Rule.** Focus outlines adapt to the background surface: light, marigold, coral, and lime contexts use a `3px solid #1447E6` outline (`2px` offset); dark ink and electric cobalt contexts (`[data-surface="ink"]`, `[data-surface="cobalt"]`) switch to a `3px solid #C6FF00` outline (`2px` offset); focused text fields suppress the outer outline and render an internal `inset 0 0 0 3px #1447E6` frame (`#B42318` when invalid).

## Typography

**Display Font:** `Barlow Condensed` (with `ui-sans-serif, system-ui, sans-serif` fallback; loaded weights `700`, `800`, `900`)
**Body Font:** `Golos Text` (with `ui-sans-serif, system-ui, sans-serif` fallback; loaded weights `400`, `500`, `600`, `700`)
**Label/Mono Font:** `Azeret Mono` (with `ui-monospace, SFMono-Regular, monospace` fallback; loaded weights `500`, `600`, `700`)

**Character:** Heavy condensed uppercase poster display headlines slam down vertical rhythm with tight tracking and compressed leading, balanced by open, readable geometric sans prose and precision tabular monospace restricted strictly to numeric telemetry and file formats.

### Hierarchy
- **Display** (`900`, `2.65rem` mobile / `3.85rem` `sm` / `4.35rem` `lg`, line-height `0.88`, tracking `-0.02em`, uppercase, `text-wrap: balance`): Flagship hero headline only (`h1`).
- **Headline** (`900`, `2.25rem` mobile / `3rem` `sm`, line-height `0.95`, tracking `-0.02em`, uppercase, `text-wrap: balance`): Major below-the-fold section headings (`h2`). Above-the-fold compact step headers step down to `1.5rem` mobile / `1.75rem` `sm` (line-height `1.0`) so the strip anchors the initial viewport cleanly.
- **Title** (`800`–`900`, `1.4rem`–`2.25rem`, line-height `0.96`–`1.05`, tracking `-0.015em` to `0.01em`, uppercase): Card and bento module titles (`1.875rem`–`2.25rem`), interactive deck style readout (`1.95rem`), catalog cell titles (`1.75rem`), accordion questions (`1.5rem`, weight `800`), BrandMark wordmark (`1.5rem`), and step titles (`1.4rem`).
- **Control Display** (`800`–`900`, `1rem`–`1.125rem`, line-height `1.1`, tracking `0.03em`, uppercase): Primary CTA labels (`1.125rem`), header navigation tabs (`1.0625rem`, weight `800`), deck transport and style selectors (`1.0625rem`), arrangement buttons (`1.125rem`), and inline catalog action triggers (`1rem`).
- **Body** (`400`–`600`, `0.875rem`–`1.125rem`, line-height `1.375`–`1.625`, `text-wrap: pretty`): Section leads (`1rem`–`1.125rem`), card descriptions and accordion answers (`0.9375rem`), compact cell descriptions (`0.8125rem`–`0.875rem`). Uses weight `500`–`600` on saturated marigold or dark ink fills to prevent stroke thinning. Constrain body measure to `46ch`–`64ch`.
- **Label** (`700`, `0.75rem`, line-height `1.35`, tracking `0.02em`–`0.04em`, uppercase): Form labels, optional role selector buttons, language switch controls, section-group captions, spec-list keys, and status notices. Minimum UI label floor is `0.75rem` (`12px`).
- **Data / Mono** (`600`–`700`, `0.75rem`–`0.875rem`, line-height `1.2`, tracking `0.03em`–`0.05em`, `font-variant-numeric: tabular-nums`): BPM counters (`124 BPM`), bar counts (`8 COMPASSOS`), sequential workflow badges (`01` / `02` / `03` at `0.875rem`), and technical audio I/O codes (`MP3 · WAV · AIFF`, `WAV`, `STEMS`, `MIDI`).

### Named Rules
**The Data-Only Mono Rule.** `Azeret Mono` with tabular numerals (`font-variant-numeric: tabular-nums`) is strictly restricted to numeric measurements, step indices, and audio format codes. Never use monospace for headlines, navigation, body prose, or marketing labels.

**The Zero-Eyebrow Hierarchy Rule.** Every section and feature card leads directly with its uppercase `Barlow Condensed` heading and `Golos Text` body text. Never stack decorative uppercase kickers or micro-eyebrow pills above headings.

## Layout

All primary page content sits inside a centered `1152px` (`72rem`) container with `16px` horizontal padding on mobile stepping to `32px` at `640px` (`sm`) and above. A sticky Matte Poster Stock header (`60px` minimum height, `3px solid #0B0B0C` bottom rule, `z-index: 40`) pins navigation, language toggle, and waitlist access to the top edge; when audio previews play on narrow viewports (`<640px`), a dedicated dark True Ink Black transport ribbon docks directly beneath the header bar so the top row never wraps or overflows.

Major sections below the initial fold separate via full-bleed `3px solid #0B0B0C` top dividers and breathe on a `56px` mobile / `80px` desktop vertical padding rhythm (`2xl` / `3xl`), with generous `scroll-mt-20` to `scroll-mt-24` anchor offsets clearing the sticky header. Structural layouts alternate density cleanly across breakpoints (`sm: 640px`, `md: 768px`, `lg: 1024px`):
- **Asymmetric Two-Up Opening:** `1.15fr` poster frame beside `0.85fr` interactive rack (`lg`, `20px` gap, equal stretched heights) anchored directly underneath by a flush 3-column horizontal step strip (`md: 3 cols`).
- **Architectural Shared-Border Catalog:** One outer flagship shell containing a notice header bar and a seamless multi-column cell grid (`1 col` -> `2 col` at `768px` -> `3 col` at `1024px`) joined by `2.5px` ink channels.
- **Asymmetric 12-Column Bento:** Four contrasting modules (`7/5` top pair, `6/6` bottom pair at `1024px+`, `24px` gutter) balancing white, true-black, and marigold massing.
- **Split Index & Accordion:** `320px` heading rail beside a single flush shared-border accordion shell (`1fr`, `56px` gap at `1024px+`).
- **Conversion Panel & Grounded Footer:** Balanced `1.05fr / 1fr` Electric Cobalt frame above a full-bleed True Ink Black footer (`safe-area-inset-bottom` aware, `40px`–`48px` top padding).

Interactive controls enforce a `44px` minimum tap height on mobile viewports, tightening selectively to `36px`–`40px` at `640px+` for dense rack controls and header switches.

## Elevation & Depth

Depth is strictly planar and print-mechanical: solid zero-blur offset shadows in True Ink Black (or Electric Cobalt beneath dark ink blocks) separate flagship outer shells and pressable actions from the matte paper canvas, while internal compartments remain completely flat inside shared borders. There are no Gaussian drop shadows, frosted glass blurs, or ambient glows anywhere in the system.

### Shadow Vocabulary
- **Flagship Outer Frame** (`box-shadow: 8px 8px 0 #0B0B0C`): Reserved for primary hero blocks, interactive studio racks, full catalog shells, and closing conversion panels (`3px` outer border).
- **Standard Outer Frame** (`box-shadow: 6px 6px 0 #0B0B0C`): Used on secondary structural shells — the 3-step horizontal strip, light and marigold bento modules, and the FAQ accordion container (`2.5px` outer border).
- **Dark Ink Frame** (`box-shadow: 6px 6px 0 #1447E6`): Used on dark True Ink Black outer modules so offset depth remains legible against matte paper rather than disappearing into a black shadow (`2.5px` outer border).
- **Primary Action & Desktop Nav** (`box-shadow: 4px 4px 0 #0B0B0C`): Resting state for mechanical `.nb-btn` buttons and the joined desktop navigation bar (`2.5px` border).
- **Hover Press & Resting Input** (`box-shadow: 3px 3px 0 #0B0B0C`): Resting elevation for sharp text inputs, and intermediate hover state for primary buttons paired with `transform: translate(1px, 1px)`.
- **Sunk / Active Press** (`box-shadow: 0 0 0 #0B0B0C`): Active pressed or latched playing state (`[data-sunk="true"]`) paired with `transform: translate(4px, 4px)` and an inset `2px solid currentColor` double-keyline (`inset: 3px`).
- **Focused Input Inset** (`box-shadow: inset 0 0 0 3px #1447E6, 3px 3px 0 #0B0B0C`): Active focus state for text inputs, switching the inset frame to `#B42318` when `aria-invalid="true"`.

### Named Rules
**The Outer-Shell Shadow Rule.** Hard offset shadows (`4px`–`8px`) belong exclusively to outer architectural shells, primary mechanical buttons, the joined desktop navigation bar, and resting form inputs. Inner cells — style catalog entries, rack selector buttons, arrangement toggles, BPM steppers, role bars, accordion rows, and confirmation boxes — sit completely flush inside shared `2.5px` ink dividers with zero nested offset shadows.

**The Mechanical Collapse Rule.** Pressable buttons physically travel into their own offset shadow: hovering translates `1px, 1px` and trims the shadow to `3px`; pressing or latching `[data-sunk="true"]` translates `4px, 4px` and collapses the shadow to `0px` over `100ms cubic-bezier(0.2, 0.9, 0.3, 1)`, revealing an inset `2px` keyline (`inset: 3px`). Under `prefers-reduced-motion: reduce`, positional transforms disable (`transform: none`) and all transition durations clamp to `0.01ms` while fill and keyline cues remain active.

## Shapes

The entire visual system commits to strict **zero-radius right-angled geometry (`0px`)** — every frame, button, input, segmented toggle, badge, BrandMark emblem, synth meter bar, beat LED, bullet square, and scrollbar track terminates in crisp `90°` corners.

Three border weights establish architectural hierarchy without relying on gradients or soft dividers:
- **Heavy Structural Border (`3px solid #0B0B0C`):** Full-bleed section top dividers, sticky header bottom edge, footer top edge, and flagship outer shells.
- **Standard Architectural Border (`2.5px solid #0B0B0C`):** Standard outer frames, buttons, inputs, BrandMark square, info plaques, and shared-border compartment grids.
- **Internal Divider & Keyline (`2px solid #0B0B0C`):** Internal card rules, inline catalog action triggers, spec list separators, alert borders, format badges, and inset active double-keylines (`inset: 3px`). On dark ink and electric cobalt surfaces, secondary interior hairlines shift to translucent white (`rgba(255, 255, 255, 0.2)`–`rgba(255, 255, 255, 0.3)`).

Multi-cell grids (style rack, arrangement bar, catalog grid, role selector) achieve uniform shared borders without double-thick `5px` seams by setting the parent background to True Ink Black (`#0B0B0C`) with a `2.5px` outer border and `2.5px` grid gap (or `divide-x-[2.5px]` / `divide-y-[2.5px]` rules). The BrandMark anchors the brand silhouette as a `36px × 36px` Acid Lime square with a `2.5px` ink border housing three crisp vertical ink equalizer bars. UI icons stay linear vector SVGs (`12px`–`20px`, `2.5px`–`3px` strokes) with solid filled Play/Stop polygons on audio transport triggers.

## Components

Tactile, mechanical, and flush-compartmentalized — primary actions press like studio hardware switches while nested controls snap cleanly inside shared ink channels.

### Buttons
- **Shape:** Sharp rectangular (`0px` radius), `2.5px solid #0B0B0C` border on mechanical buttons; `2px solid #0B0B0C` flat border on flush in-cell triggers.
- **Primary (Conversion CTA):** Signal Coral (`#FF4D2E`) fill with True Ink Black (`#0B0B0C`) uppercase `Barlow Condensed` label (`1.125rem`, weight `900`, tracking `0.03em`), `48px` height (`44px` mobile), `0 20px` padding, resting `4px 4px 0 #0B0B0C` offset shadow, inline right-arrow icon (`16px`).
- **Transport (Play / Stop):** Sound-System Marigold (`#FFD026`) resting fill with Play icon; switches to Acid Lime (`#C6FF00`) with Stop square and latches `[data-sunk="true"]` (`translate(4px, 4px)`, `0px` shadow, inset `2px` ink keyline) while audio plays. Confirmed waitlist triggers in the header also shift to Acid Lime with a check icon.
- **Hover / Focus / Disabled:** Mechanical buttons shift `translate(1px, 1px)` with `3px 3px 0` shadow on hover (`100ms`), collapse flush (`translate(4px, 4px)`, `0px` shadow + inset keyline) on `:active`, show adaptive `3px` cobalt/lime `:focus-visible` outlines, and dim to `75%` opacity (`cursor: not-allowed`) with an inline spinner while submitting.
- **Secondary / Flush Row Action:** Clean Card White (`#FFFFFF`) or Matte Poster Stock (`#F4F3EC`) fill, `2px` ink border, zero nested shadow; hovers to Sound-System Marigold (`#FFD026`), and flips to True Ink Black (`#0B0B0C`) fill with Acid Lime (`#C6FF00`) text and inset lime keyline when that row is playing.

### Chips & Segmented Controls
- **Style:** Flush shared-border groups (`2.5px solid #0B0B0C` outer frame, `#0B0B0C` background with `2.5px` gaps or `2.5px` vertical dividers, zero nested shadows). Used for optional waitlist role selection (`Golos Text` `0.75rem`, weight `700`, uppercase), language switchers (`PT`/`EN`), and 4-moment arrangement bars (`Barlow Condensed` `1.125rem`).
- **State:** Resting cells use Clean Card White (`#FFFFFF`) and hover to Matte Poster Stock (`#F4F3EC`). Selected cells lock into Acid Lime (`#C6FF00`, role chips) or Sound-System Marigold (`#FFD026`, language switch & arrangement tabs) with the inset `2px` ink double-keyline (`inset: 3px`). Dark-surface language switchers sit on True Ink Black with `rgba(255, 255, 255, 0.3)` strokes and highlight active choices in Marigold.
- **Static Badges / Plaques:** Sharp `2px` ink-bordered rectangles in Matte Poster Stock (`#F4F3EC`), Electric Cobalt (`#1447E6` with white `Azeret Mono` format codes), or Sound-System Marigold (`#FFD026` batch status stamps) — never rounded pills.

### Cards / Containers
- **Corner Style:** Sharp `0px` across all shells and compartments.
- **Background:** Matte paper canvas hosts color-blocked outer shells in Sound-System Marigold (`#FFD026`), Electric Cobalt (`#1447E6`), True Ink Black (`#0B0B0C`), and Clean Card White (`#FFFFFF`).
- **Shadow Strategy:** Outer shells carry `8px 8px 0 #0B0B0C` (flagship), `6px 6px 0 #0B0B0C` (standard), or `6px 6px 0 #1447E6` (dark ink). Nested cells inside catalog grids, step strips, and FAQ accordions carry zero offset shadows.
- **Border:** `3px solid #0B0B0C` on flagship outer shells; `2.5px solid #0B0B0C` on standard shells and internal compartment dividers; `2px` internal sub-rules.
- **Internal Padding:** `16px`–`24px` (`md`–`lg`) on dense hero, deck, and catalog compartments; `24px`–`32px` (`lg`–`xl`) on spacious feature bento modules and conversion panels.

### Inputs / Fields
- **Style:** Sharp `0px` rectangle, `2.5px solid #0B0B0C` border, Clean Card White (`#FFFFFF`) fill, `3px 3px 0 #0B0B0C` offset shadow, `48px` desktop height (`44px` mobile), `0 14px` padding, `Golos Text` `1rem` mobile / `0.9375rem` desktop (`caret-color: #1447E6`, placeholder `rgba(69, 69, 77, 0.85)`).
- **Focus:** Replaces outer focus outline with an internal `inset 0 0 0 3px #1447E6` frame while preserving the `3px 3px 0 #0B0B0C` shadow (`120ms ease`).
- **Error & Confirmation:** Invalid inputs switch to `border-color: #B42318`, `background: #FFF1F0`, and an inset `#B42318` focus frame, paired with a sharp `2px`-bordered Error Wash alert banner (`role="alert"`). Confirmed waitlist entries swap the form for a flat `2.5px` ink-bordered white status card (`role="status"`) with a `28px` Acid Lime checkmark box and underlined edit/remove text actions.

### Navigation
- **Desktop Header:** Sticky matte-paper bar (`60px` min-height, `3px` ink bottom border) pairing the BrandMark on the left, a joined 4-segment navigation bar (`2.5px` ink border, `4px 4px 0 #0B0B0C` shadow, `40px` height, `Barlow Condensed` `1.0625rem` uppercase; resting white, hover Marigold, scroll-active Acid Lime with inset keyline) in the center, and compact Stop pill (when playing), `PT`/`EN` toggle, and Coral/Lime waitlist button on the right.
- **Mobile Navigation:** Collapses center nav and desktop waitlist button below `1024px` (`lg`) into a `44px × 44px` mechanical menu button opening a full-width white drawer of `44px`-tall `2px`-bordered links plus a full-width waitlist CTA. Closes on `Escape` (restoring button focus) or outside pointer press. When audio plays below `640px`, a dedicated dark-ink transport ribbon docks cleanly beneath the top bar.

### Interactive Sound-System Preview Rack
The signature interactive module sits inside a flagship Electric Cobalt (`#1447E6`) frame (`3px` ink border, `8px 8px 0 #0B0B0C` shadow, `data-surface="cobalt"`). Its top header pairs the selected style's condensed uppercase title (`1.95rem`) with a commanding Marigold/Lime mechanical Play/Stop CTA. Beneath it sits a flat `2.5px`-bordered `±1` BPM stepper (`Azeret Mono` tabular readout, optional reset button) opposite a tabular section bar counter, a flush 6-style 2-column selector rack (resting white, selected Marigold, active playing Acid Lime with inset keyline), and a 4-moment arrangement bar. Anchoring the module is a True Ink Black (`#0B0B0C`, `data-surface="ink"`) 4-voice synth meter strip with 4 square beat LEDs and 4 live vertical meter wells (`95ms cubic-bezier(0.22, 1, 0.36, 1)` height transition; resting flat at baseline, lighting Acid Lime on triggered hits and Marigold while playing), closed by a translucent top rule and an honest browser-preview disclaimer.

## Do's and Don'ts

### Do:
- **Do** use sharp `0px` corners and solid `2.5px`–`3px` True Ink Black (`#0B0B0C`) frames across every outer surface, button, input, badge, and compartment.
- **Do** reserve hard offset shadows (`4px`–`8px`, zero blur) for outer shells, primary mechanical buttons, the desktop navigation bar, and resting inputs, while keeping inner grids and accordion rows completely flush inside shared `2.5px` ink dividers.
- **Do** pair Sound-System Marigold (`#FFD026`), Signal Coral (`#FF4D2E`), and Acid Lime (`#C6FF00`) strictly with True Ink Black (`#0B0B0C`) text, and pair Electric Cobalt (`#1447E6`) with Clean Card White (`#FFFFFF`) and Ice Cobalt Tint (`#E6EEFF`).
- **Do** apply the mechanical collapse press state (`translate(4px, 4px)`, `0px` shadow, inset `2px` double-keyline) on active buttons and `[data-sunk="true"]` latched controls, disabling transforms cleanly under `prefers-reduced-motion: reduce`.
- **Do** adapt `:focus-visible` outlines by surface — Electric Cobalt (`#1447E6`) on light/warm fills, Acid Lime (`#C6FF00`) on `[data-surface="cobalt"]` and `[data-surface="ink"]`, and an inset `3px` border inside focused inputs.
- **Do** restrict `Azeret Mono` (with `tabular-nums`) strictly to BPM readouts, bar counts, step numbers, and audio format codes (`MP3`, `WAV`, `AIFF`, `STEMS`, `MIDI`).
- **Do** use the Electric Cobalt offset shadow (`6px 6px 0 #1447E6`) on dark True Ink Black outer frames so elevation stays crisp against the matte paper ground.

### Don't:
- **Don't** introduce rounded corners, pill badges, circular avatars, blurred drop shadows, neon glows, or gradient fills anywhere in the interface.
- **Don't** nest offset drop shadows inside already-framed outer containers (such as giving individual style catalog cards, rack cells, role chips, or FAQ rows their own offset shadows).
- **Don't** put white text on Signal Coral (`#FF4D2E`, `3.31:1` contrast fail) or Graphite Muted (`#45454D`) text on marigold, lime, coral, cobalt, or dark ink surfaces.
- **Don't** stack decorative uppercase kickers or micro-eyebrow pills above `Barlow Condensed` section headings or feature card titles.
- **Don't** set marketing headlines, navigation items, or body prose in `Azeret Mono`, and don't drop interactive or informational labels below the `0.75rem` (`12px`) floor.
- **Don't** place a dark black offset shadow under a True Ink Black (`#0B0B0C`) frame where the shadow merges invisibly into the container border.
