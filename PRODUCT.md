# Product

<!-- impeccable:product-schema 1 -->

## Platform

web

## Users

- **Primary user:** Club and event DJs preparing sets who need to turn an existing track into a fresh, floor-ready remix in a new style quickly — without opening a DAW.
- **Secondary beneficiaries:** Producers and creators who also value exporting separate stems and MIDI to keep editing in their DAW, while keeping the entry point effortless for DJs.

## Product Purpose

Remix Studio is a native macOS desktop software that turns any song (MP3, WAV, or AIFF) into a studio-grade remix in a chosen musical direction while keeping the original vocals clean, in time, and in key.

The web project in `site/` serves as Remix Studio's pre-launch marketing home page and early-access waitlist. Success means DJs immediately understand the musical result, trust that the output sounds like real studio work, and join the macOS early-access waitlist.

## Positioning

Instead of garbling audio or producing robotic vocals, Remix Studio isolates and preserves the original vocal cleanly and builds a new arrangement around it — drums, bass, keys, vocal chops, builds, breaks, and drops — locked to the song's tempo and key. Combined with native macOS performance ("use the full performance of your machine for breathtaking results") and six club-focused styles (including Brazilian Bass and baile Funk alongside Piano House, Big Room, House, and UK Garage), it gives DJs an exclusive, playable version in minutes without DAW overhead.

## Operating Context

- DJs work from local audio libraries on Mac (MP3, WAV, AIFF) preparing sets for clubs, parties, and events.
- They choose a style or describe the mood, adjust BPM and arrangement sections (Intro, Verse, Build, Drop), preview a single section before generating the full song, and export full-fidelity WAV masters (plus optional stems and MIDI).
- The site is currently in pre-launch mode: visitors discover the product in Portuguese (default) or English and reserve a spot on the macOS early-access waitlist (`VITE_WAITLIST_ENDPOINT` optional webhook/API, with local fallback during development).

## Capabilities and Constraints

- **Platform exclusivity (product):** macOS only for now. Future copy and pages must not promise Windows, Linux, mobile, or a web-app version of Remix Studio.
- **Six native musical styles:** Brazilian Bass, Funk, Piano House, Big Room, House, and UK Garage.
- **Audio I/O:** Accepts MP3, WAV, and AIFF; exports WAV master, separate stems (vocals, drums, bass, keys), and MIDI.
- **Bilingual site:** Portuguese (`pt-BR`, default) and English (`en`) across all public copy, controls, validation messages, and metadata.
- **Strictly non-technical public vocabulary:** Public-facing site copy must never mention C++, JSON, LLMs, AI model names, htdemucs, internal schemas/pipelines, or engineering implementation details. Speak purely in music, rhythm, arrangement, and studio craft.
- **Developer-only features excluded:** Never advertise or mention A/B or ABX testing (`Teste A/B`) on the public site; it is strictly an internal developer tool.
- **Explicitly undecided commercial facts (do not invent):** Pricing, license model (one-time vs subscription), exact launch date, system minimum version copy, and waitlist batch size are undecided during pre-launch.

## Brand Commitments

- **Product name:** Remix Studio.
- **Binding macOS performance statement:**
  - PT-BR: *"Feito para macOS. Use todo o desempenho da máquina para resultados de tirar o fôlego."*
  - EN: *"Built for macOS. Harness the full performance of your machine for breathtaking results."*
- **Footer restraint:** Do not place a "Feito para macOS" / "Built for macOS" badge or note in the footer.
- **Voice:** Direct, musical, confident, and grounded in what the DJ controls and hears — never developer-centric or hype-filled.
- **Native app look (decided 2026-12-20):** the macOS app is "macOS puro": no brand identity of its own, Apple's standard executed well (craft bar: Logic Pro, Música, the Xcode inspector), system colors, native controls. Remix and Set/AutoMix share one shell; technical panels live in a collapsible inspector. The poster-press identity in DESIGN.md belonged to the removed site and does not apply to the app.

## Evidence on Hand

- **Available now:**
  - Product specification and real musical style presets derived from `exemplos/` and `README.md`.
  - Interactive browser groove preview in `site/src/components/StudioDeck.tsx` (synthesized via Web Audio in `site/src/audio/grooveEngine.ts`) clearly presented as an interactive preview rather than a recorded track demo.
- **Not yet available (must not be fabricated):**
  - No real before/after remix audio recordings cleared for publication.
  - No real macOS app screenshots or product videos ready to embed.
  - No real DJ testimonials, customer logos, user counts, or speed benchmarks.

## Product Principles

1. **Speak music, never machinery:** Every headline, label, and control describes rhythm, vocals, sections, and dancefloor impact — never internal code or models.
2. **Respect the DJ's time:** Lead with how fast a track goes from original file to playable remix without opening a DAW; keep deeper export/arrangement depth accessible without cluttering the core promise.
3. **Protect vocal integrity as the core proof:** Clean, natural vocals locked in time and key are what separate Remix Studio from muddy audio generators.
4. **Honest pre-launch restraint:** Show real interactive musical capability, never invented social proof, fake screenshots, unannounced platforms, or premature pricing.
5. **Bilingual parity from day one:** Portuguese and English are equal first-class expressions of the brand, sharing the same musical precision and zero-jargon discipline.
