<p align="center"><img src="docs/images/logo.png" width="120" alt="VoiceAction logo"></p>
<h1 align="center">VoiceAction</h1>
<p align="center"><b>Talk to your Mac. A local AI understands, clicks, types and checks that it worked.</b></p>
<p align="center"><a href="README.fr.md">Version française</a> · MIT · macOS 26+ · Apple silicon · prototype</p>

![VoiceAction home screen](docs/images/accueil.png)

## Why this repository is public

This project already does real things, but it is not finished, and it has become too complex for me to take further alone in the time I have. Rather than let it sleep on my Mac, I am opening it. **I am curious to see whether other people can go further than I did.**

I also think it can be a good complement to [FreeFall](https://github.com/walidboulanouar/freefall), the open-source alternative to OpenAI Skydive. FreeFall is ahead on speed, polish and community. VoiceAction explored another road: everything on local models, with a strict "prove it" rule after every action. Take the ideas, take the code, merge what is useful.

## What is different: local AI first

| | OpenAI Skydive | FreeFall | VoiceAction |
|---|---|---|---|
| Open source | No | Yes (MIT) | Yes (MIT) |
| Models | OpenAI only | Any, cloud by default (GPT-6.1 Terra), local possible | **Built and tested on local models** |
| Where your screen goes | To OpenAI | To the model you pick | Stays on your own Macs by default |
| How it clicks | Live view of the screen | Accessibility elements, or pixels | Numbered Accessibility elements first; a visual click exists as a last resort |
| Maturity | Commercial product | Young, very active | Personal prototype |

*Skydive and FreeFall columns: from FreeFall's own documentation and press coverage, December 2026. Corrections welcome.*

**We never measured the very large, very smart models.** Every score below comes from local models that fit on a 16 GB or a 128 GB Mac. How far does the same system go with a frontier model as its brain? I don't know. That is the first experiment I would love someone to run, and the [MCP gate](plugins/voiceaction/README.md) is there for it.

## How it works

```mermaid
flowchart LR
  V["Your voice"] --> E["Ear<br/>speech to text"]
  E --> C["Brain<br/>local LLM + vision"]
  C --> B["Arms<br/>VoiceAction (Swift)"]
  B --> M["Your Mac apps"]
  M -- "what is on screen now" --> C
  B -- "proof or failure" --> C
  C --> P["Voice<br/>text to speech"]
  X["Any MCP client<br/>Claude Code, Codex…"] --> B
```

- **The arms** (`app/VoiceAction`, Swift) read a window through macOS Accessibility, turn it into a short numbered list (`#12 link "Drafts"`), do **one** gesture, then read the window again. A click counts only if something on screen proves it.
- **The brain** is called **Ana** (`app/Ana`, Python). She listens, chooses the next gesture, looks at a screenshot when the list is not enough, and answers out loud in French.
- **The gate** (`plugins/voiceaction`) lets another AI use the same arms over MCP, with the same protections.

## What it can do

- **Apps and sites:** open an app or a website said in many different ways, search, click, scroll, go back, open a tab.
- **Forms and menus:** fill a field, tick a box, sort, choose an option in a list, close a cookie banner or a pop-up.
- **Mail (Gmail):** open a message by sender or subject, prepare a reply or a new draft, attach a document.
- **Messages:** prepare a WhatsApp message to an authorised contact, and send it only after your spoken "yes".
- **Everyday requests:** Spotify, timers, time and date, calculations.
- **Any Mac app:** read its menus and build a list of possible actions, then remember what was proven to work.
- **Bigger jobs:** hand a task over to Claude, or let an MCP client drive the Mac step by step.

Direct commands work in French and English. Ana herself speaks French.

![Commands screen](docs/images/consignes.png)

### It learns, one proven gesture at a time

Each app and site gets its own list of actions. An action becomes "safe" only once VoiceAction has seen it work. You can remove any of them.

![Learning screen](docs/images/apprentissage.png)

### It asks before anything serious

Sending, deleting, calling and sharing are off by default. When you turn one on, VoiceAction itself reads the recipient and the full text aloud and waits for your "yes". The AI can never say yes for you, and never types a password or a card number.

**What can leave your Mac:** an artist name looked up on Deezer when you ask for similar music, whatever you hand over to Claude, and an optional cloud vision test (OpenRouter) that is off at launch and needs your own key.

![Protected actions](docs/images/envois.png)

### The brain can be changed

There is no button for it yet, but one file is enough to switch to another local model, or to use a bigger one running on a second Mac. If that Mac is off, a smaller local model takes over.

![Brain screen](docs/images/cerveau.png)

## Local models tested, and the best ones

Measured in December 2026 on my own test sets, which are small. Read them as a ranking, not as universal scores.

**Brain and eyes**

| Model | Runs on | Understand the request (/66) | Find the button in a list (/25) | Find it on a screenshot (/25) |
|---|---|---|---|---|
| **Qwen 4 35B-A3B** (best overall) | 128 GB Mac | 54 | **25** | **25** |
| Qwen 3.5 122B | 128 GB Mac | **57** | **25** | 24 |
| Qwen 3.5 35B | 128 GB Mac | 46 | 19 | 23 |
| **Gemma 4 12B** (best on 16 GB) | 16 GB Mac | 54 | 24 | 19 |
| Nemotron 3.5 Bolt E4B | 16 GB Mac | 45 | 22 | not tested |
| Gemma 4 E4B | 16 GB Mac | 41 | 21 | not tested |
| Sico-GUI 9B | 16 GB Mac | 37 | 20 | 20 |
| Qwen 3.5 4B (installed by default) | 16 GB Mac | 33 | 16 | 19 |

**Ear** (30 sentences read by one French speaker, normal microphone)

| Model | Wrong words | Names heard correctly |
|---|---|---|
| **Cohere Transcribe 2.0** (best) | **15.8 %** | **35 / 36** |
| Whisper large-v3-turbo | 22.3 % | 31 / 36 |
| Cohere Transcribe 2.0 nano | 23.9 % | 30 / 36 |
| Parakeet TDT 0.6B v3 | 28.3 % | 28 / 36 |

**Voice:** Pocket TTS (Kyutai), with the first sound in about 0.1 s.

## Where it really stands

Version 0.31.1, best local setup, on real websites. Requests were given as text; the full chain with a live microphone has not been measured.

| Test | Result |
|---|---|
| Open a site, said in many ways (version 0.30.2) | 26 / 28 |
| Use menus, filters, checkboxes, quantities | 17 / 22 |
| Complete journeys (search, open, choose, basket) | **10 / 16** |

The median request takes about 11 seconds, and the longest took over a minute. That is slow. What still fails:

- "Open the first result": all 6 failed journeys are of this kind.
- Pages that open a panel after a click: the brain is told "the page changed", not *what* changed.
- Loops: it can click, scroll, and click the same thing again.
- Memory: it remembers music and app names, not facts about you.

## Anna, the character: only a rough draft

The idea was a face on the desktop that listens, thinks and speaks with you. What exists today is a **degraded prototype**: short AI-generated clips cut out and looped in a transparent window. The lips do not follow the words, the picture is low resolution, and the hair is cut at the top. It was too complicated for me to do properly, and there is a lot of room for progress.

![Anna, draft character](docs/images/anna-etats.png)

These pictures only show the direction. The videos are not in the repository; the window code is (`app/Personnage`, `CharacterPanel.swift`), so you can bring your own character. Anna is a fictional character made with AI, not a real person.

## Where to start if you want to go further

1. **Plug in a much smarter model** and run the same tasks. How much of the gap is the brain, and how much is the system?
2. **Tell the brain what changed.** VoiceAction already computes the added and removed controls (`changes(since:)` in `AssistantScene.swift`); the pilot in `raccords.py` does not use them yet. FreeFall does.
3. **Tell it the page continues below.** That signal was off in 140 decisions out of 144.
4. **Break loops** the way FreeFall does: spot the repeated step, say why it failed, skip it.
5. **Send the picture along with the list** for "the first" or "the second".
6. **Start transcribing during the silence** at the end of a sentence, to answer sooner.
7. **Connect the two projects:** VoiceAction's proof and permission rules inside FreeFall, or FreeFall's planner on top of VoiceAction's arms.

## Try it

You need an Apple silicon Mac, macOS 26 or later and Xcode 26 or later. The steps are in [docs/INSTALLATION.md](docs/INSTALLATION.md). Expect to tinker: it was built for one Mac, and a full installation on a brand-new one has not been tested.

The code comments are in French and tell the story of the tests. "Alex" and the other people named there are fictional.

I may be slow to answer issues. Forks are welcome, and so is telling me what you built.

## Credits and licence

MIT, see [LICENSE](LICENSE). VoiceAction stands on [Peekaboo](https://github.com/openclaw/Peekaboo) and AXorcist by Peter Steinberger (MIT, included in `vendor/`), llama.cpp and whisper.cpp (MIT), and Pocket TTS by Kyutai (code MIT, model CC BY 4.0). Models are downloaded separately and keep their own licences. VoiceAction is not affiliated with OpenAI, FreeFall or any app it can control.
