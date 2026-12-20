port module Ports exposing
    ( broadcastError
    , broadcastStarted
    , broadcastStopped
    , broadcastViewersChanged
    , cancelSnapshot
    , captureRender
    , clipboardRead
    , clipboardReadFailed
    , closeQrScanner
    , competitionCommand
    , competitionEvent
    , copyTextToClipboard
    , copyToClipboard
    , downloadStudioIo
    , dropReverseParticipant
    , fileContentReceived
    , fileLoadError
    , gamepadState
    , geometryFlattenFailed
    , geometryFlattened
    , liveAnimationReceived
    , liveError
    , liveSnapshotReceived
    , liveStatusChanged
    , openQrScanner
    , pushLiveAnimation
    , pushLiveSnapshot
    , pushReverseSnapshot
    , qrCodeScanned
    , qrScannerError
    , readClipboard
    , rememberHintSeen
    , requestFileUpload
    , requestGeometryFlatten
    , requestThumbnails
    , reverseParticipantLeft
    , reverseParticipantUpdated
    , reverseStatusChanged
    , saveSnapshot
    , setUrlHash
    , snapshotFailed
    , snapshotProgress
    , snapshotReady
    , startBroadcast
    , stopBroadcast
    , storeLanguage
    , testCommand
    , testReply
    , thumbnailLoaded
    )

{-| Ports for brick-play: the geometry flattening worker and the part thumbnail
pipeline (`initThumbnails` in `packages/brick-frame-viewport/runtime/thumbnail-pipeline.js`).
-}

import Bytes exposing (Bytes)
import Game.Gamepad as Gamepad
import Json.Decode
import Json.Encode


{-| Ask JS to flatten geometry. Payload is JSON text.
-}
port requestGeometryFlatten : String -> Cmd msg


{-| Flattened geometry as JSON text.
-}
port geometryFlattened : (String -> msg) -> Sub msg


{-| The worker failed.
-}
port geometryFlattenFailed : (String -> msg) -> Sub msg


{-| Ask JS to render (or fetch from its cache) a thumbnail of each kit part in
its colour. `rgb` is the colour in 0–1, from the LDraw colour table.
-}
port requestThumbnails : List { file : String, color : Int, rgb : List Float } -> Cmd msg


{-| A rendered thumbnail as a data URL, with the part's .dat title (`""` when
unknown). Parts that cannot be rendered send nothing.
-}
port thumbnailLoaded : ({ file : String, color : Int, url : String, title : String } -> msg) -> Sub msg


{-| Update the browser URL hash with a binary payload.
-}
port setUrlHash : List Int -> Cmd msg


{-| Copy binary link payload to the system clipboard (compressed as #b/<base64url> by JS).
-}
port copyToClipboard : List Int -> Cmd msg


{-| Copy plain text (such as a full live watch URL) to the system clipboard.
-}
port copyTextToClipboard : String -> Cmd msg


{-| Ask the offline path tracer for a 1920 × 1080 render. The value is the
request built by `Viewport.snapshotRequest`: the camera and every visible triangle.
-}
port captureRender : Json.Encode.Value -> Cmd msg


{-| The snapshot modal was closed while the render was running: stop the path tracer.
-}
port cancelSnapshot : () -> Cmd msg


{-| Path tracer progress: the fraction done, the samples taken so far, and the
stage, frame and timing details that `SnapshotModal.setProgressValue` decodes.
-}
port snapshotProgress : (Json.Encode.Value -> msg) -> Sub msg


{-| The path tracer failed; the string is a message for the user.
-}
port snapshotFailed : (String -> msg) -> Sub msg


{-| Receive when high-resolution render capture is ready for preview.
-}
port snapshotReady : ({ dataUrl : String, filename : String } -> msg) -> Sub msg


{-| Request file download of the approved snapshot.
-}
port saveSnapshot : { dataUrl : String, filename : String } -> Cmd msg


{-| Request download of the model as a BrickLink Studio `.io` archive containing `model.ldr`.
-}
port downloadStudioIo : { filename : String, ldrText : String } -> Cmd msg


{-| Opt-in browser acceptance-test command. Only the dev-only JS bridge sends
these requests (`?testApi=1`); the reply includes the request id.
-}
port testCommand : (Json.Decode.Value -> msg) -> Sub msg


{-| Result of an opt-in browser acceptance-test command.
-}
port testReply : Json.Encode.Value -> Cmd msg


{-| Remember in this browser that the first-selection hint has been shown, so it
is not shown again. The JS side writes a flag to localStorage inside a try/catch.
-}
port rememberHintSeen : () -> Cmd msg


{-| Persist chosen language ("fi" or "en") to local storage.
-}
port storeLanguage : String -> Cmd msg


{-| Broadcaster: Ask JS to initialize WebRTC broadcaster and connect to signaling.
-}
port startBroadcast : () -> Cmd msg


{-| Broadcaster: Terminate broadcast session and disconnect all peers.
-}
port stopBroadcast : () -> Cmd msg


{-| Broadcaster: Send updated HashPayload byte list to all connected viewers.
-}
port pushLiveSnapshot : List Int -> Cmd msg


{-| Broadcaster: Send updated animation playing state to all connected viewers.
-}
port pushLiveAnimation : Bool -> Cmd msg


{-| Broadcaster: Received from JS when room is established.
-}
port broadcastStarted : ({ roomId : String, watchUrl : String } -> msg) -> Sub msg


{-| Broadcaster: Received when broadcast stops.
-}
port broadcastStopped : (() -> msg) -> Sub msg


{-| Broadcaster: Number of active viewers connected.
-}
port broadcastViewersChanged : (Int -> msg) -> Sub msg


{-| Broadcaster: Signaling or WebRTC error.
-}
port broadcastError : (String -> msg) -> Sub msg


{-| Viewer: Received full HashPayload binary update from broadcaster.
-}
port liveSnapshotReceived : (List Int -> msg) -> Sub msg


{-| Viewer: Received animation playing state from broadcaster.
-}
port liveAnimationReceived : (Bool -> msg) -> Sub msg


{-| Viewer: Connection state ("connecting", "live", "reconnecting", "ended").
-}
port liveStatusChanged : (String -> msg) -> Sub msg


{-| Viewer: Error message from connection failure.
-}
port liveError : (String -> msg) -> Sub msg


{-| Participant: Send snapshot update to host in reverse sharing.
-}
port pushReverseSnapshot : { name : String, bytes : List Int, brickCount : Int } -> Cmd msg


{-| Participant: Connection state ("connecting", "live", "reconnecting", "ended").
-}
port reverseStatusChanged : (String -> msg) -> Sub msg


{-| Reverse Host: Participant snapshot received from participant.
-}
port reverseParticipantUpdated : ({ id : String, name : String, bytes : List Int, thumbnail : String, brickCount : Int, lastSeen : Int } -> msg) -> Sub msg


{-| Reverse Host: Participant disconnected.
-}
port reverseParticipantLeft : (String -> msg) -> Sub msg


{-| Reverse Host: Drop / remove a participant and close their WebRTC connection.
-}
port dropReverseParticipant : String -> Cmd msg


{-| Xbox / standard gamepad state snapshots from `gamepad.js`.
-}
port gamepadState : (Gamepad.State -> msg) -> Sub msg


{-| Competition: a command for `competition.js` (see `docs/plans/competition-mode.md` §6.2):
`{cmd:"create",settings,starter,totp?}`, `{cmd:"model",bytes,final}`, `{cmd:"setName",name}`,
`{cmd:"rename",name}`, `{cmd:"kick",seat}`, `{cmd:"startNow"}`, `{cmd:"endNow"}`,
`{cmd:"fullscreen",on}`.
-}
port competitionCommand : Json.Encode.Value -> Cmd msg


{-| Competition: a server message (payload base64 already turned into byte
arrays), a connection `status`, or `created` / `createFailed` (see `BuildGame.eventDecoder`).
-}
port competitionEvent : (Json.Decode.Value -> msg) -> Sub msg


{-| Open the native `.ldr`/`.mpd`/`.dat`/`.io` file picker (`initBricksRuntime`).
-}
port requestFileUpload : () -> Cmd msg


{-| Contents of an uploaded or dropped LDraw file (`initBricksRuntime`).
-}
port fileContentReceived : (String -> msg) -> Sub msg


{-| Error message when an uploaded or dropped LDraw file could not be read.
-}
port fileLoadError : (String -> msg) -> Sub msg


{-| Ask JS to read plain text from the system clipboard (`builder-share.js`).
-}
port readClipboard : () -> Cmd msg


{-| Plain text read from the system clipboard.
-}
port clipboardRead : (String -> msg) -> Sub msg


{-| Clipboard read failed (`"denied"`, `"unsupported"`, or `"error"`).
-}
port clipboardReadFailed : (String -> msg) -> Sub msg


{-| Open the camera QR code scanner overlay (`qr-camera-scanner.js`).
-}
port openQrScanner : () -> Cmd msg


{-| Close the camera QR code scanner overlay (`qr-camera-scanner.js`).
-}
port closeQrScanner : () -> Cmd msg


{-| Raw trimmed string decoded from a QR code (`qr-camera-scanner.js`).
-}
port qrCodeScanned : (String -> msg) -> Sub msg


{-| Localized error message when the QR scanner fails to open or read.
-}
port qrScannerError : (String -> msg) -> Sub msg
