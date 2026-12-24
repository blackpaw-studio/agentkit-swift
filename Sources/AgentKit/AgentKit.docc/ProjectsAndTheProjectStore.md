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
    <root files>          the files the app opted in to, if any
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

### Root files

An app can keep a few files of its own at a project's root by listing them in `ProjectStore(root:rootFiles:)`. Each is a ``RootFile``: an exact name, a size cap and whether the agent may edit it. There are none by default.

```swift
let store = ProjectStore(root: root, rootFiles: [
    RootFile(name: "Settings.json", maxBytes: 65_536, isAgentEditable: true),
    RootFile(name: "Cover.png", maxBytes: 4_194_304, isAgentEditable: false),
])
```

A name is plain ASCII (letters, digits, `.`, `_`, `-`), doesn't start with a dot, isn't a `.swift` file and isn't something the project folder already holds; ``RootFile/isValidName(_:)`` says whether one qualifies. The initializer stops on a name that doesn't, a repeated or reserved name, or a cap below one byte.

The agent's `read_file`, `write_file`, `edit_file`, `delete_file` and `grep_files` take an editable root file by its exact name, as UTF-8 text within the cap, and their descriptions name those files. `list_files` shows every root file that exists and marks the ones the agent can't edit. Another spelling or case, a path, a symbolic link or a folder is refused. A root file is never a source: it isn't in ``Project/fileOrder`` or in what a build copies.

An app's own prefix, passed to ``AgentChat`` as `prefix:`, gets the same mentions on the file tools it takes unchanged from ``AgentPrefix``.

### Checkpoints

``AgentChat`` takes a checkpoint of the project before each request, so ``AgentChat/undo()`` can put the files back. ``AgentSnapshotStore`` is what holds them. A checkpoint covers every source file and its order, a copy of `Assets/` and `Tests/`, `Packages.resolved` and the root files, byte for byte and including which were absent (one taken before a root file was enabled, or by a version that didn't cover `Tests/`, leaves that alone on restore); one that covers settings also holds the project's build settings, approved domains and notes.

Undo keeps no copy of what it replaces, so it leaves files the agent can't change as they are: root files that aren't ``RootFile/isAgentEditable``, anything in `Tests/` but `Tests/<name>.swift`, and sources, root files and tests under one of the policy's ``ToolPolicy/readOnlyPathPrefixes``. The chat's next message tells the agent what the user changed in them. The policy is the chat's own at the time of the Undo; a checkpoint doesn't record one, so a file that is no longer protected is restored like any other. A protected source that is gone comes back only when the Undo removes a source the checkpoint doesn't list, since that may be the same file under a new name. Restoring a checkpoint puts everything back.

There are two kinds, kept apart so that a chat operation never touches the other:

- **Agent checkpoints** belong to a chat and live with it. Starting a new chat or opening an old one swaps them.
- **Manual and before-restore checkpoints** belong to the project and survive across chats.

A checkpoint is written to a temporary folder and renamed into place, so a crash never leaves half of one. ``AgentSnapshotStore/restore(id:)`` takes a before-restore checkpoint first, so a restore can itself be undone; ``AgentSnapshotStore/restoreExactly(id:)`` doesn't, which makes it safe to run again after an interruption. Both validate the checkpoint before changing anything. Old checkpoints age out: 30 agent ones and 20 others are kept.

``AgentChatArchive`` keeps the chats you've moved away from, so a user can reopen an older conversation along with its checkpoints.
