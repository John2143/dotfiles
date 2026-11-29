---
description: This skill make sure we don't have any left open context in this chat.
argument-hint: ''
allowed-tools: read, write, edit, bash, grep, find, glob, lsp, astgrep, task, ask, todo, websearch, webfetch, browser, eval, mcp__ai_tasks_find_action, mcp__ai_tasks_do_action, mcp__ai_tasks_tasks_list, mcp__ai_tasks_tasks_read, mcp__ai_tasks_tasks_create, mcp__ai_tasks_tasks_update, mcp__ai_tasks_tasks_delete, mcp__ai_tasks_task_comments_list, mcp__ai_tasks_task_comments_create, mcp__ai_tasks_task_comments_update, mcp__ai_tasks_labels_list, mcp__ai_tasks_projects_list, mcp__ai_tasks_projects_read, mcp__ai_tasks_users_search
---
Sweep before answering — answer what you can yourself instead of asking. Nothing is off limits here: arbitrary bash, any file, any board action — verify rather than speculating.

- Repo state: `git status`, `git diff --stat`, `git stash list`, `git worktree list` — anything uncommitted, stashed, or a worktree left behind?
- Chat state: any open todo items, background jobs, or `agent-*` timers still running?
- Board: open cards this chat touched (`mcp__ai_tasks_tasks_list`) — close finished ones, comment the result, create cards for real follow-ups. Anything that is not urgent enough to do in this session gets documented on its card and deferred; see the note on deferral at the end. Anything the direct tools do not cover goes through `mcp__ai_tasks_find_action` then `mcp__ai_tasks_do_action`.
- Files: scratch/temp files we created, or docs the chat made stale.

Then answer plainly:

Anything else here? any cards to cleanup? any final remarks or thing we should urgently follow up on? Anything we might leave behind when we're done?

Especially: Are there any decisions that we made in this chat which we should write into docs? or into cards? or anything else? Write them now — Edit/Write for docs, `mcp__ai_tasks_tasks_create` for cards — instead of only proposing to.

You may ask questions.

Write a report on what you have done.

Then close on what the sweep actually found. The two endings are mutually exclusive — pick one:

- Sweep came back empty: nothing uncommitted or stashed, no worktree, process, timer or todo of ours left running, every card this chat touched either closed or left open with a comment saying where the work stands and what would restart it, every decision written down. Then say, verbatim and as the last line: "We are all done, exit". Always give this line when you are ready to exit — do not imply it, trail off, or restate it in other words.

- Sweep found something: a known bug left unfixed, a doc still contradicting reality, a card whose state would mislead the next reader (stale, undocumented, or claiming work that never happened), a process or worktree of ours still up, a decision not yet written down, anything you would call urgent or hand off. Then do not say "We are all done, exit". End with what remains, what it affects, what it would take to close it, and the decision or answer you need from the user.

Deferring is not a fault and an open card is not a blocker. A card that is open and documented — current state, next step, why it stopped — is complete work for this chat: the next session picks it up cold. Unless it must happen right now (production is broken, data is at risk, a secret is exposed), do not keep this session running on it: write the state onto the card, then move on. What actually blocks the exit is a card nobody could resume from.

The exit line is a verdict on the sweep, not a sign-off at the end of a chat. Never say it in the same breath as a fault or anything urgent still in play — if you are still reporting unfinished work, you are not all done. But never reach the end ready to exit and leave the verdict unsaid either: the exit line is the answer to "are we done?", so say it.
