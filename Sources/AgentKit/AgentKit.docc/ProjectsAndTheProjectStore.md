# Projects and the Project Store

How a project is kept on disk, and how the agent's changes are checkpointed and undone.

## Overview

A project is a folder. ``ProjectStore`` is a value type over a root folder, and a project lives in `<root>/<UUID>/`. The disk is the source of truth: there is no database, and the store keeps no state beyond its root, its clock and its UUID generator, all of which you inject.

### Layout

```
<root>/<project UUID>/
    project.json          the manifest (``Project``)
    ContentView.swift     the Swift sources, in the manifest's file order
    Assets/               non-Swift files, kept in the app bundle
    Tests/                test sources, compiled only by a tests build
    Packages.resolved     the pinned Swift packages
    agent/
        thread.json       the active chat
        notes.md          the agent's notes for the project
        snapshots/        the active chat's checkpoints
        checkpoints/      manual and before-restore checkpoints, kept across chats
```

The manifest, ``Project``, records the name, bundle ID, file order, icon, ``BuildSettings``, the network domains the user approved and the template it started from. Manifests written by earlier versions decode with defaults for fields they lack.

### Creating and changing projects

```swift
let store = ProjectStore(root: root)
let project = try store.create(name: "Tally", template: .list)
try store.write(file: "ContentView.swift", contents: source, in: project.id)
let files = try store.load(project.id).fileOrder
```

``ProjectStore/create(name:isAutomaticName:template:files:)`` takes one of the starter ``ProjectTemplate`` cases, or `files:` of the app's own. Every file name is checked (a plain name ending in `.swift`, no duplicates, nothing in ``ProjectStore/reservedFileNames``) before anything is written. ``ProjectStore/list()`` reports the projects it found, the folders whose manifest is missing or corrupt, and a read error if the folder couldn't be read.

``ProjectAssetStore`` and ``ProjectAttachmentStore`` are the stores for a project's assets and for the files a user attaches to a chat. Both refuse a path that would leave their folder and never follow a symbolic link.

### Checkpoints

``AgentChat`` takes a checkpoint of the project before each request, so ``AgentChat/undo()`` can put the files back. ``AgentSnapshotStore`` is what holds them. A checkpoint covers every source file and its order, a copy of `Assets/` and `Packages.resolved`; one that covers settings also holds the project's build settings, approved domains and notes.

There are two kinds, kept apart so that a chat operation never touches the other:

- **Agent checkpoints** belong to a chat and live with it. Starting a new chat or opening an old one swaps them.
- **Manual and before-restore checkpoints** belong to the project and survive across chats.

A checkpoint is written to a temporary folder and renamed into place, so a crash never leaves half of one. ``AgentSnapshotStore/restore(id:)`` takes a before-restore checkpoint first, so a restore can itself be undone; ``AgentSnapshotStore/restoreExactly(id:)`` doesn't, which makes it safe to run again after an interruption. Both validate the checkpoint before changing anything. Old checkpoints age out: 30 agent ones and 20 others are kept.

``AgentChatArchive`` keeps the chats you've moved away from, so a user can reopen an older conversation along with its checkpoints.
