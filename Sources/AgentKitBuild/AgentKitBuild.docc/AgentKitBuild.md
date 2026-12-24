# ``AgentKitBuild``

Build, install and run apps on an iOS device, around a compiler your app supplies.

## Overview

`AgentKitBuild` is the part of an on-device app builder that sits between a project's files and a running app. It gets an iOS SDK onto the device, plans the compiler and linker command lines, puts the built app bundle together, installs it, talks to it while it runs and exports it. It also imports projects and signing certificates.

It does not contain a compiler, a linker, a runtime that loads the built app, or any views. Your app brings those, and a ``BuildHost`` with its own names. See <doc:GettingStarted>.

It is a separate product of the AgentKit package, so an app that only chats doesn't get it. It adds about 4 MB of SDK index files to the app, besides its code and strings. It compiles for iOS 17 and macOS 14. Its tests run on macOS; it has not been tested on a physical device from this package.

The companion product `AgentKitGuestCapture` is C code for the process that runs the built app. It records the app's output, crashes and hangs.

## Topics

### Essentials

- <doc:GettingStarted>
- ``BuildHost``

### The iOS SDK

- ``SDKLibrary``
- ``SDKSetupModel``
- ``SDKCatalog``
- ``SDKLocator``
- ``SDKInstaller``
- ``SDKIndexLoader``
- ``FileIndexSource``
- ``AppleDownloadCookie``
- ``ToolchainGate``
- ``SDKProblem``
- ``SDKDownloadError``

### Compiling and linking

- ``ToolchainLayout``
- ``BuildEnvironment``
- ``BuildArgs``
- ``BuildOptions``
- ``BuildMode``
- ``ToolchainInfo``
- ``ModuleCachePath``

### The built app

- ``GuestBundleAssembler``
- ``GuestInstaller``
- ``IPAExporter``

### While the app runs

- ``GuestSession``
- ``OnDemandShot``
- ``GuestStepDriver``
- ``GuestNotifyChannel``
- ``GuestNotificationScheduler``
- ``PreviewDriver``

### Projects, links and certificates

- ``ProjectImporter``
- ``ProjectImportModel``
- ``RunLink``
- ``RunLinkRouter``
- ``CertificateImportCoordinator``
- ``CertificateImportGate``
- ``CertificateKeychain``
- ``KeychainItems``
