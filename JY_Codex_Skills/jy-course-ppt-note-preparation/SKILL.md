---
name: jy-course-ppt-note-preparation
description: Expand course or training PPT speaker notes into direct-read teaching scripts, especially when the user asks to enrich lecture remarks, only edit notes/备注, match speaking duration, explain concepts in detail, and preserve slide body content.
---

# JY Course PPT Note Preparation

Use this skill when the user wants to prepare, expand, rewrite, or standardize PPT speaker notes for teaching decks, training decks, chapter lectures, review sessions, or report-style courseware.

Typical triggers:

- The task involves `.pptx` files and the user wants only speaker notes/备注 edited.
- The user asks for a chapter or slide range to be expanded into a 1-3 hour lecture.
- The user wants notes that can be read aloud directly by a non-expert teacher.
- The user wants concept definitions, examples, analogies, cases, teaching punchlines, or classroom prompts embedded into notes.

## Outcome Contract

The output must satisfy all of these unless the user explicitly overrides them:

- Edit only speaker notes for the requested slide range.
- Preserve slide body content, images, layout, and notes outside the requested range.
- Write direct-read lecture prose, not outline fragments.
- Match note density to the requested or implied speaking time.
- Explain new concepts concretely enough that a teacher can read the notes without extra prep.
- Keep note labels on one line, such as `【建议时长】2分钟` and `【可直接讲稿】`.

## Workflow

1. Inspect the deck and confirm the exact slide range, chapter scope, and any boundary constraints such as “only edit notes”.
2. Read the target slides to determine chapter structure, page types, and likely speaking-time allocation.
3. If the user requests web enrichment or current cases, gather official or primary sources and integrate them into the relevant slides.
4. Draft notes page by page using the patterns in `references/course-ppt-note-template.md`.
5. Validate that only notes changed, requested slides are covered, out-of-range content is preserved, and note formatting remains intact.

## Writing Rules

- Default to Chinese unless the deck or user requires another language.
- Write as if the teacher may be unfamiliar with the material.
- Prefer complete sentences and continuous paragraphs over compressed prompts.
- For sparse slides, expand with definitions, use cases, examples, analogies, scene descriptions, and memorable lines rather than repeating slide text.
- Put the actual teaching content into `【可直接讲稿】`; do not leave vague placeholders such as “补充讲法”, “展开讲”, or “可举例说明”.
- Avoid repetitive filler transitions like repeating the same opener on many slides.
- If the user wants “直接朗读版”, every key point should already be fully verbalized.

## Required Content Per Slide

Unless the slide is purely decorative, each page should usually contain:

- `【建议时长】`
- `【本页定位】` when it helps orient the teacher
- `【可直接讲稿】`

And usually at least two of these:

- `【知识点展开】`
- `【例子/类比】`
- `【课堂互动】`
- `【教学金句】`

## Case and Source Rules

When using external material:

- Prefer official government, standards, university, vendor, or primary project sources.
- Use current sources when the task asks for recent or latest cases.
- Integrate the case into the actual note text instead of appending a loose reading list.
- Keep citations or source mentions out of the note body unless the user explicitly wants them there.

## PPT Editing Guardrails

- Do not modify slide body XML, images, layouts, charts, or theme content unless the user explicitly asks.
- When editing package internals, touch only notes-related parts.
- If a recovery or merge operation risks copying slide relationships, media, or body content, stop and switch to a notes-text-only rewrite workflow.
- After edits, verify that the deck still matches the original body content and media for non-note parts.

## Validation Checklist

Before finishing:

- Requested slide range has notes.
- Notes outside the requested range are preserved.
- `【】` labels remain on the same line as their field names and values.
- Note text length roughly matches speaking time.
- Repeated filler phrasing has been reduced.
- Slide body and media remain unchanged.

## Reference

Load `references/course-ppt-note-template.md` when drafting or checking note structure, per-minute density, and page-type-specific writing patterns.
