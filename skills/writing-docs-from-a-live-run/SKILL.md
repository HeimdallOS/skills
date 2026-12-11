---
name: writing-docs-from-a-live-run
description: Write or update a HeimdallOS documentation page (tutorial, how-to or explanation on heimdallos.github.io) from a real run on a cluster, with commands and output copied from that run, an asciinema recording and a GIF. Use whenever a page tells a user to do something.
---

<!-- SPDX-License-Identifier: Apache-2.0 -->

# Writing documentation from a live run

Every page that tells a user to do something is written after the steps were run on a real HeimdallOS cluster.
Commands and output come from that run, not from the code or from memory, and the terminal recording ships with the page.
A reader can then trust that the page works, and a reviewer can see what happened.

## Where the documentation lives

The website is HeimdallOS/heimdallos.github.io (Hugo).
Guides are under `content/docs/`, split by what the reader wants:

| Section | For a reader who |
|---|---|
| `tutorials/` | is new and wants to learn by doing one thing end to end |
| `how-to/` | knows HeimdallOS and has one task to finish |
| `explanation/` | wants to understand why something works the way it does |
| `reference/` | looks up a field, a flag or an API method; generated from the code, do not write by hand |

A page keeps its recordings in a folder of the same name: `content/docs/tutorials/first-cluster.md` uses the `.cast`, `.gif` and `.png` files in `content/docs/tutorials/first-cluster/`. Follow that page as the example.

## Steps

1. Write down the reader and the goal in one sentence: who arrives at this page, and what they can do when they leave.
2. Get a clean cluster of the version the page is for: an edge release or a release, on a throwaway virtual machine or on the runners. Never on a laptop.
3. Record each part of the task as you do it:

   ```sh
   asciinema rec --cols 100 --rows 30 --idle-time-limit 2 build.cast
   # run the commands of this part, exactly as the page will show them
   # exit the shell to stop the recording
   agg --font-size 16 build.cast build.gif
   ```

   One recording per part keeps the GIFs short. Cut long waits with `--idle-time-limit`, not by editing the cast.
4. Copy commands and their output from the recording into the page. Shorten long output with a line `...`, never by rewriting it. Keep the addresses from the run rather than inventing new ones, and cut out keys, tokens and certificates.
5. Write the page in this order: what the reader will have at the end, what they need before starting, the steps, how to check that it worked, and what to do when a step fails (with the real error message you saw or provoked).
6. Embed each GIF as an image whose text says what it shows and how much it was sped up, and link the `.cast` file under it, as `first-cluster.md` does:

   ```markdown
   ![Building talosctl, played at 25 times the real speed](build.gif)

   Recording: [build.cast](build.cast).
   ```

   Say at the top of the page on which date and with which build the run was made.
7. Open a pull request in heimdallos.github.io that says which build and cluster the run used, and links any issue you found on the way.

## Rules for the text

- English, plain words, full sentences, sentence-case headings, no emoji. Each step says what the command does and why, before the command.
- Explain a term before you use it. Do not assume that the reader knows Talos.
- Write "HeimdallOS" for the system and `talosctl` for the command-line tool. Do not call our releases, images or tools "Talos"; mention Talos only when you speak about Talos itself, for example in a migration guide.
- Never copy or paraphrase pages from `siderolabs/docs`; they have no license. Write from your own run.
- When the page tells the reader that a component from Talos or Sidero Labs is removed or replaced, say why and what replaces it.
- No "simply", "just" or "easily". If a step were easy, the reader would not need the page.

## Before the pull request

- Run the page once more from the top on a fresh cluster, following only the text. Fix every place where you needed to know something the page does not say.
- Every command on the page appears in a recording, and every recording matches the current text.
