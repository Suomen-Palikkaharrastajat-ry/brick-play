module Main exposing
    ( Flags
    , Model
    , Msg(..)
    , Participant
    , SnapshotMotion(..)
    , accomplishmentBanner
    , accomplishmentBannerIn
    , clearable
    , dockOverlapWidth
    , dockPlacement
    , hashFor
    , helpRows
    , init
    , isParticipantDimmed
    , kitItemName
    , main
    , paintColours
    , parseReverseHostRoom
    , parseReverseParticipantRoom
    , remainingCount
    , remainingForItem
    , setBuildAllowed
    , shareHash
    , snapshotAnimationMotion
    , snapshotAnimationPlan
    , snapshotFrameStart
    , snapshotFrameTime
    , snapshotModalMotion
    , subscriptions
    , swatchBackground
    , technicMode
    , thumbnailRequests
    , update
    , view
    , viewToast
    )

{-| Main application for Brick Play.

A free-building studio with kit inventory tracking and stud snapping. There is
no axis gizmo: a drag on a part moves it relative to the view, a drag on empty
space pans and a right-drag orbits. A double-click (or double-tap) on a part
opens its context ring (`Ring`), a cluster of round buttons beside the part that
turns, tips, raises, lowers and deletes it, glues it (free building), and moves it
with a W A S D Q E pad. The ring's move step (`Step`: Stud, ½ stud, or Bit) also
sets the keyboard nudges and body drags. Shift+drag prefers the closest snap
candidate. Tab and Shift+Tab select the next or
previous part, and W A S D Q E move the selected part (the camera moves when
nothing is selected). The camera has its own control bottom-right, the shared
camera globe (`UI.CameraGlobe`): drag it to orbit, tap it to fly there, and use
its zoom slider and reset button. On a narrow portrait window (a phone) the bottom
area shows either the dock or the camera globe, switched by a toggle button, and
the dock is shown first.

There are three modes, chosen by the URL hash (see `Link` for the formats):

  - **Free building / Editable model** (no hash, `free=1`, or an editable binary hash):
    the dock is the curated catalog of `Free.Catalog`, unlimited, with a colour row
    that sets the colour of the parts added next and a search box over the whole
    part library (`parts-index.json`, loaded on first use). Parts can be glued to
    the board (the Glue button, or `L`): a glued part is locked, and a glued part
    is written as `0 !PALIKKA GLUED`.
  - **Parts set / Puzzle** (a set or partially built set hash with a non-empty kit):
    the dock is the counted kit (`parts=`, or the default 10 yellow bricks for a
    bare `model=`). Glued parts are locked and cannot be unglued, and the Glue
    button is hidden. Clear keeps the glued parts.
  - **Fixed model** (a fixed model hash with an empty kit): every part on the board
    is glued and locked, and there is no catalog dock.

Each dock card is a rendered picture of the part (`UI.PartCard.compactView`, fed
by the shared thumbnail pipeline through `Ports`).

Technic mode is derived, not set: it is on when the document holds a gear that
`Technic.Machine` recognises, or when a puzzle's kit lists a gear. In Technic
mode the play button shows and Space plays and pauses the machine; the gear mesh
status pill, automatic tooth alignment and the accomplishment banner come on, and
drags keep their height. Outside it, Space is unbound and the play button is
hidden. Technic parts (gears, axles, beams, pins) go on the shared axle line in
either mode (`Technic.Placement`), and other parts rest on the ground. Any
edit stops a running machine and rewinds it to 0.

The top-left toolbar holds the menu (`UI.HamburgerMenu` — share options, download
.io, undo, redo, delete and clear), a visible ? button that opens the shortcut
list, the play button (in Technic mode), and any temporary info pills (Bit step,
Tidy up, gear mesh status, first-select hint, touch part name, and the
accomplishment banner), growing horizontally so the vertical space above the
brick palette stays completely free. Escape closes the menu first. An opened link
offers only similar or lesser shares in the menu: editable offers Share editable
model, Share parts set and Share fixed model; a parts set offers Share parts set
and Share fixed model; a fixed model offers only Share fixed model.

Tidy up (`Studio.Health`) checks the build after each change: a studded part that
sits off the stud grid, or parts that overlap, show a pill in the top-left bar
("2 loose bricks · Tidy up"). A healthy build shows nothing. The pill opens a
preview: the parts that move are outlined, a translucent ghost shows each new
place, and Apply makes all the moves one undo step. While the preview is open
editing is paused; Escape or Cancel leaves the build as it was.

The first time a part is selected a small hint in the top-left bar says how to open
the ring. It goes after five seconds, or when the ring opens, and is remembered
per browser (`hintSeen`, a flag the JS side keeps in localStorage).

-}

import Array
import Browser
import Browser.Dom
import Browser.Events
import BuildGame
import Bytes exposing (Bytes)
import Competition exposing (Competition)
import CompetitionExport
import CompetitionStage
import Data
import Dict exposing (Dict)
import EmbeddedParts
import FeatherIcons
import Free.Catalog as FreeCatalog
import Game.BuildLoad as BuildLoad
import Game.BuilderLayout as BuilderLayout
import Game.BuilderPad as BuilderPad exposing (GamepadRepeat, RepeatDir(..), RepeatSource(..), YButtonState)
import Game.Gamepad as Gamepad
import Game.Modal as Modal
import Game.QrShare as QrShare
import Game.XboxHints as XboxHints exposing (Button(..))
import Gear.Placements as Placements
import Html exposing (Html, button, div, h1, h2, header, input, li, p, span, strong, text, ul)
import Html.Attributes as Attr
import Html.Events exposing (onClick, onFocus, onInput, preventDefaultOn)
import Html.Keyed as Keyed
import Http
import I18n exposing (Language(..))
import Json.Decode as Decode
import Json.Encode as Encode
import LDraw.ColorData as ColorData
import LDraw.Colors as Colors
import LDraw.Connectivity as Connectivity
import LDraw.Document as Document
import LDraw.Resolve as Resolve
import LDraw.Types exposing (LDrawLine)
import LDraw.Writer
import Link
import Math.Matrix4 as Mat4
import Math.Vector3 as Vec3 exposing (Vec3)
import Ports
import Process
import QRCode
import Render.Camera as Camera
import Render.Style as Style
import Ring
import Set exposing (Set)
import ShareModal
import Shortcuts as PlayShortcuts
import Simulation
import Step
import Studio.Colours as Colours
import Studio.Core as Core
import Studio.Floor as Floor
import Studio.GearFeedback as GearFeedback
import Studio.Gizmo as Gizmo
import Studio.HashPayload as HashPayload
import Studio.Health as Health
import Studio.PartIndex as PartIndex
import Studio.PartSearch as PartSearch
import Studio.Shortcuts as StudioShortcuts exposing (TurnDirection(..))
import Studio.Step exposing (StepSize(..))
import Studio.UrlPayload as UrlPayload exposing (PartKitItem)
import Svg.Attributes
import Task
import Technic.Animation as Animation exposing (Animated)
import Technic.Catalog as Catalog
import Technic.Machine as Machine exposing (MachineState)
import Technic.Placement as Placement
import Time
import UI.Button as Button
import UI.CameraGlobe as CameraGlobe
import UI.Focus as Focus
import UI.HamburgerMenu as HamburgerMenu
import UI.Icon as Icon
import UI.PartCard as PartCard
import UI.ShortcutHelp as ShortcutHelp
import UI.SnapshotModal as SnapshotModal
import Viewport
import Viewport.Framing exposing (ViewPreset(..))
import Viewport.Shortcuts as ViewportShortcuts


{-| Application flags received from JavaScript runtime.
-}
type alias Flags =
    { ldrawBase : String
    , ldrawFallbackBase : String
    , initialHash : String
    , initialBytes : Maybe (List Int)
    , supportsPointerEvents : Bool
    , hintSeen : Bool
    , coarsePointer : Bool
    , language : Maybe String
    , testApiEnabled : Bool
    , baseUrl : Maybe String
    , playerName : Maybe String
    , reducedMotion : Bool
    , competition : Maybe { roomId : String, role : String }
    }


{-| Default inventory when none is provided: 10 yellow 2x4 bricks.
-}
defaultInventory : List PartKitItem
defaultInventory =
    [ { part = "3001.dat", color = 14, count = 10 } ]


{-| The height of the motor, in revolutions per minute, for the Technic machine.
-}
motorRpm : Float
motorRpm =
    30.0


{-| Main application model.
-}
type alias Model =
    { studio : Core.Model
    , free : Bool
    , inventory : List PartKitItem
    , ldrawBase : String
    , machine : MachineState
    , playing : Bool
    , currentTime : Float
    , simulation : Simulation.Model
    , animated : Animated
    , activeTab : FreeCatalog.Tab
    , paintColour : Int
    , search : Search
    , helpOpen : Bool
    , menuOpen : Bool
    , windowWidth : Int
    , windowHeight : Int
    , thumbnails : Dict String Thumbnail
    , globeDrag : Maybe CameraGlobe.Drag
    , cameraShown : Bool
    , lastTapped : Maybe String
    , toast : Maybe { message : String, id : Int }
    , toastCounter : Int
    , snapshotModal : Maybe SnapshotModal.Model
    , savedTwoFingerOrbits : Maybe Bool
    , shareModal : Maybe ShareModal.Model
    , loadModal : Maybe { pasteText : String, pasteError : Maybe String }
    , baseUrl : String
    , tidy : List Health.Fix
    , tidyOpen : Bool
    , stepSize : Step.StepSize
    , ringPart : Maybe Int
    , lastTap : Maybe { x : Float, y : Float, millis : Int, part : Maybe Int }
    , hintSeen : Bool
    , coarsePointer : Bool
    , language : Language
    , testApiEnabled : Bool
    , hint : Maybe Int
    , hintCounter : Int
    , liveBroadcasting : Bool
    , liveRoomId : Maybe String
    , liveWatchUrl : Maybe String
    , liveViewerCount : Int
    , viewerRoom : Maybe String
    , viewerStatus : String
    , reverseParticipantRoom : Maybe String
    , reverseStatus : String
    , participantName : String
    , reverseHostRoom : Maybe String
    , participants : Dict String Participant
    , inspectedParticipant : Maybe String
    , competition : Maybe Competition
    , reducedMotion : Bool
    , nowMillis : Int
    , motorSpeed : Float
    , requestedMotorIndex : Maybe Int
    , motorHighlight : Maybe Int
    , motorHighlightCounter : Int
    , floorEnabled : Bool
    , gamepad : Gamepad.Pad
    , dockCursor : Int
    , lastSelectedIds : Set Int
    , gamepadRepeat : Maybe GamepadRepeat
    , yButtonState : YButtonState
    }


{-| A participant in a reverse sharing session.
-}
type alias Participant =
    { id : String
    , name : String
    , bytes : List Int
    , thumbnail : String
    , brickCount : Int
    , lastSeen : Int
    , status : String
    , disconnectedAt : Maybe Int
    }


{-| A rendered dock image: its data URL and the part's .dat title (`""` when
unknown). Kept under `PartCard.thumbnailKey file color`.
-}
type alias Thumbnail =
    { url : String
    , title : String
    }


{-| The dock's part search: what was typed, the part library once it has been
fetched (`parts-index.json` is only read when the search is first used), and the
matches for the query.
-}
type alias Search =
    { query : String
    , index : SearchIndex
    , results : List PartIndex.Part
    }


{-| Whether the part library has arrived.
-}
type SearchIndex
    = NotLoaded
    | Loading
    | Loaded PartIndex.PartIndex
    | Failed String


{-| The most matches the dock lists at once.
-}
resultLimit : Int
resultLimit =
    40


{-| The colours the free dock's colour row offers, in row order (LDraw codes:
black, blue, green, red, white, light bluish gray, tan, yellow).
-}
paintColours : List Int
paintColours =
    -- Original favorites
    [ 14
    , 15
    , 4
    , 1
    , 2
    , 0
    , 71
    , 19

    -- Additional solids
    , 5
    , 3
    , 6
    , 27
    , 28
    , 72
    , 84
    , 86
    , 89
    , 212
    , 226
    , 268
    , 85

    -- Translucent / water colors
    , 47
    , 43
    , 41
    , 33
    , 34
    , 35
    , 42
    , 36
    , 57
    , 46
    , 52
    , 10375
    , 293

    -- Metallic / Chrome / Pearl colors
    , 334 -- Chrome Gold
    , 383 -- Chrome Silver
    , 80 -- Metallic Silver
    , 82 -- Metallic Gold
    , 300 -- Metallic Copper
    , 297 -- Pearl Gold
    , 315 -- Flat Silver
    , 316 -- Titanium Metallic
    ]


{-| Messages handled by the Brick Play application.
-}
type Msg
    = StudioMsg Core.Msg
    | AddPart PartKitItem
    | AddFreePart { file : String, color : Int, name : String }
    | SetFreeTab FreeCatalog.Tab
    | SetPaintColour Int
    | SearchInput String
    | SearchOpened
    | SearchLoaded (Result Http.Error PartIndex.PartIndex)
    | ToggleGlue
    | Undo
    | Redo
    | Delete
    | Cut
    | Copy
    | Paste
    | Duplicate
    | ToggleGroupLock
    | Group
    | Ungroup
    | TurnSelection TurnDirection
    | RaiseSelection
    | LowerSelection
    | MoveSelection StudioShortcuts.NudgeDirection
    | SetStepSize Step.StepSize
    | ToggleBitDrag
    | OpenRing Int
    | CloseRing
    | SelectNeighbour Bool
    | TapTimed Float Float Int
    | HideHint Int
    | Clear
    | FitView
    | DownloadIo
    | TogglePlay
    | ToggleMotorDirection
    | SetMotorSpeed Float
    | SetMotorGear (Maybe Int)
    | ClearMotorHighlight Int
    | Tick Float
    | ToggleRealistic
    | ToggleFloor
    | CaptureSnapshot
    | SnapshotRender
    | SnapshotSetAspect SnapshotModal.AspectPreset
    | SnapshotReframe
    | SnapshotReady { dataUrl : String, filename : String }
    | SnapshotProgress Encode.Value
    | SnapshotFailed String
    | SnapshotSave { dataUrl : String, filename : String }
    | SnapshotClose
    | SnapshotInteraction SnapshotModal.InteractionMsg
    | TestCommand Decode.Value
    | GlobePressed ( Float, Float )
    | GlobeMoved ( Float, Float )
    | GlobeReleased
    | ZoomTo Float
    | ZoomDone
    | ResetView
    | ToggleCameraPanel
    | ToggleHelp
    | ToggleMenu
    | CloseMenu
    | SetLanguage Language
    | OpenTidy
    | CancelTidy
    | ApplyTidy
    | OpenShareModal
    | CloseShareModal
    | OpenLoadModal
    | CloseLoadModal
    | LoadPasteChanged String
    | SubmitLoadPaste
    | RequestLoadClipboard
    | LoadClipboardReceived String
    | LoadClipboardFailed String
    | OpenLoadQrScanner
    | LoadQrScanned String
    | LoadQrFailed String
    | RequestLoadFile
    | LoadFileReceived String
    | LoadFileError String
    | SelectShareKind ShareModal.ShareKind
    | CopyShareUrl
    | DismissShareCopied
    | ToggleReverseSharing
    | ToggleShareQr
    | CopyParticipantUrl
    | CopyHostUrl
    | ShareModalMsg ShareModal.Msg
    | ShareEditableModel
    | SharePartsSet
    | ShareFixedModel
    | ToggleBroadcast
    | BroadcastStarted { roomId : String, watchUrl : String }
    | BroadcastStopped
    | BroadcastViewersChanged Int
    | BroadcastError String
    | LiveSnapshotReceived (List Int)
    | LiveAnimationReceived Bool
    | LiveStatusChanged String
    | LiveError String
    | ReverseStatusChanged String
    | ReverseParticipantUpdated
        { id : String
        , name : String
        , bytes : List Int
        , thumbnail : String
        , brickCount : Int
        , lastSeen : Int
        }
    | ReverseParticipantLeft String
    | ReverseParticipantLeftAt String Int
    | ReverseHostTick Time.Posix
    | CompetitionEvent Decode.Value
    | CompetitionClock Int Time.Posix
    | CompetitionTick Time.Posix
    | NameDraftChanged String
    | SubmitName
    | KickSeat Int
    | ConfirmKick (Maybe Int)
    | StartNow
    | EndNow
    | ExtendTime
    | ExportMpd
    | ExportContactSheet
    | ToggleRemote
    | ToggleMoreActions
    | SetStageView CompetitionStage.View
    | PinSpotlight (Maybe Int)
    | StepSpotlight Int
    | SetSpotlightInterval Int
    | SetNamesShown Bool
    | SpotlightSpin Float
    | TogglePresentation
    | ExitPresentation
    | InspectSeat (Maybe Int)
    | CreateCompetition
    | CopyText String
    | InspectParticipant (Maybe String)
    | RemoveParticipant String
    | DismissToast Int
    | MenuPicked Msg
    | NoOp
    | WindowResized Int Int
    | ThumbnailLoaded { file : String, color : Int, url : String, title : String }
    | GamepadUpdated Gamepad.State


{-| Parse room ID from #/watch/:roomId or #/live/:roomId
-}
parseViewerRoom : String -> Maybe String
parseViewerRoom hash =
    let
        clean =
            String.replace "#" "" hash
                |> String.trim
    in
    if String.startsWith "/watch/" clean then
        case String.split "/" clean of
            _ :: _ :: roomId :: _ ->
                if String.isEmpty roomId then
                    Nothing

                else
                    Just (String.toUpper roomId)

            _ ->
                Nothing

    else if String.startsWith "/live/" clean then
        case String.split "/" clean of
            _ :: _ :: roomId :: _ ->
                if String.isEmpty roomId then
                    Nothing

                else
                    Just (String.toUpper roomId)

            _ ->
                Nothing

    else
        Nothing


{-| Extract the hash fragment from a URL or hash string.
-}
extractFragment : String -> String
extractFragment hash =
    case String.split "#" hash of
        _ :: after :: _ ->
            after

        _ ->
            hash


{-| Parse room ID from #/play/:roomId/b/:base64url
-}
parseReverseParticipantRoom : String -> Maybe String
parseReverseParticipantRoom hash =
    let
        clean =
            extractFragment hash
                |> String.trim

        stripped =
            if String.startsWith "/" clean then
                String.dropLeft 1 clean

            else
                clean
    in
    if String.startsWith "play/" stripped then
        case String.split "/" stripped of
            _ :: roomId :: _ ->
                if String.isEmpty roomId then
                    Nothing

                else
                    Just (String.toUpper roomId)

            _ ->
                Nothing

    else
        Nothing


{-| Extract the base64url payload string from #/play/:roomId/b/:base64url
-}
parseReverseParticipantBase64 : String -> Maybe String
parseReverseParticipantBase64 hash =
    let
        clean =
            extractFragment hash
                |> String.trim

        stripped =
            if String.startsWith "/" clean then
                String.dropLeft 1 clean

            else
                clean
    in
    if String.startsWith "play/" stripped then
        case String.split "/" stripped of
            _ :: _ :: "b" :: rest ->
                let
                    b64 =
                        String.join "/" rest
                in
                if String.isEmpty b64 then
                    Nothing

                else
                    Just b64

            _ ->
                Nothing

    else
        Nothing


{-| Parse room ID from #/grid/:roomId
-}
parseReverseHostRoom : String -> Maybe String
parseReverseHostRoom hash =
    let
        clean =
            extractFragment hash
                |> String.trim

        stripped =
            if String.startsWith "/" clean then
                String.dropLeft 1 clean

            else
                clean
    in
    if String.startsWith "grid/" stripped then
        case String.split "/" stripped of
            _ :: roomId :: _ ->
                if String.isEmpty roomId then
                    Nothing

                else
                    Just (String.toUpper roomId)

            _ ->
                Nothing

    else
        Nothing


{-| Extract direct base64url payload string from #b/:base64url or b/:base64url
-}
parseDirectBase64 : String -> Maybe String
parseDirectBase64 hash =
    let
        clean =
            extractFragment hash
                |> String.trim
    in
    if String.startsWith "b/" clean then
        Just (String.dropLeft 2 clean)

    else if String.startsWith "/b/" clean then
        Just (String.dropLeft 3 clean)

    else
        Nothing


{-| Decode a base64url-encoded compressed binary payload into HashPayload.Payload.
-}
decodeBase64UrlPayload : String -> Maybe HashPayload.Payload
decodeBase64UrlPayload =
    BuildLoad.decodeBase64Payload


{-| Default participant display name in chosen language.
-}
participantDisplayName : Language -> String -> String
participantDisplayName lang customName =
    let
        trimmed =
            String.trim customName
    in
    if not (String.isEmpty trimmed) then
        trimmed

    else
        case lang of
            Fi ->
                "Rakentaja"

            En ->
                "Builder"


{-| Send participant snapshot through Ports.pushReverseSnapshot.
-}
pushReverseSnapshotFor : Model -> Cmd msg
pushReverseSnapshotFor m =
    Ports.pushReverseSnapshot
        { name = participantDisplayName m.language m.participantName
        , bytes = liveHash m
        , brickCount = List.length (Core.getPlacements m.studio)
        }


{-| Initialize the Brick Play application.
-}
init : Flags -> ( Model, Cmd Msg )
init flags =
    let
        competitionRoute =
            -- `main.js` resolves the route (`competitionRoute` in
            -- competition.js): "participant", "spectator", "host" (a host key
            -- is on this device; the server confirms it with `host_ok`) or
            -- "hostMissing" (`#/game/ROOM/host` without a stored key).
            case flags.competition of
                Just c ->
                    Just
                        { room = String.toUpper c.roomId
                        , role =
                            if c.role == "participant" then
                                Competition.Participant

                            else
                                Competition.Spectator
                        , hostKeyMissing = c.role == "hostMissing"
                        }

                Nothing ->
                    BuildGame.parseRoute flags.initialHash
                        |> Maybe.map
                            (\route ->
                                { room = route.room
                                , role =
                                    if route.role == BuildGame.Participant then
                                        Competition.Participant

                                    else
                                        Competition.Spectator
                                , hostKeyMissing = False
                                }
                            )

        ( rawDoc, free, inventory ) =
            -- A competition's board and kit come from the server (`applyPayload`
            -- on `welcome` / `joined`); whatever the URL carries is ignored.
            if competitionRoute /= Nothing then
                ( Document.empty, True, [] )

            else
                urlBoard

        urlBoard =
            case flags.initialBytes |> Maybe.andThen HashPayload.decodeBytes of
                Just binaryPayload ->
                    let
                        isFree =
                            binaryPayload.mode == HashPayload.FreeBuilding

                        inv =
                            if isFree then
                                []

                            else
                                case binaryPayload.kit of
                                    Just k ->
                                        k

                                    Nothing ->
                                        defaultInventory
                    in
                    ( binaryPayload.document, isFree, inv )

                Nothing ->
                    case
                        parseReverseParticipantBase64 flags.initialHash
                            |> Maybe.andThen decodeBase64UrlPayload
                    of
                        Just binaryPayload ->
                            let
                                isFree =
                                    binaryPayload.mode == HashPayload.FreeBuilding

                                inv =
                                    if isFree then
                                        []

                                    else
                                        case binaryPayload.kit of
                                            Just k ->
                                                k

                                            Nothing ->
                                                defaultInventory
                            in
                            ( binaryPayload.document, isFree, inv )

                        Nothing ->
                            case
                                parseDirectBase64 flags.initialHash
                                    |> Maybe.andThen decodeBase64UrlPayload
                            of
                                Just binaryPayload ->
                                    let
                                        isFree =
                                            binaryPayload.mode == HashPayload.FreeBuilding

                                        inv =
                                            if isFree then
                                                []

                                            else
                                                case binaryPayload.kit of
                                                    Just k ->
                                                        k

                                                    Nothing ->
                                                        defaultInventory
                                    in
                                    ( binaryPayload.document, isFree, inv )

                                Nothing ->
                                    let
                                        payload =
                                            UrlPayload.decodeHash flags.initialHash

                                        doc =
                                            case payload.modelText of
                                                Just text ->
                                                    Document.parse text

                                                Nothing ->
                                                    Document.empty

                                        isFree =
                                            payload.free || String.isEmpty (String.trim (String.replace "#" "" flags.initialHash))

                                        inv =
                                            if isFree then
                                                []

                                            else if payload.partsListed then
                                                payload.parts

                                            else
                                                defaultInventory
                                    in
                                    ( doc, isFree, inv )

        vRoom =
            parseViewerRoom flags.initialHash

        rRoom =
            parseReverseParticipantRoom flags.initialHash

        rHostRoom =
            parseReverseHostRoom flags.initialHash

        isViewerMode =
            vRoom /= Nothing

        initialDoc =
            if isViewerMode || (not free && List.isEmpty inventory) then
                List.foldl (\placement acc -> Document.setGlued True placement.id acc) rawDoc (Document.placements rawDoc)

            else
                rawDoc

        config =
            { ldrawBase = flags.ldrawBase
            , ldrawFallbackBase = flags.ldrawFallbackBase
            , defaultModelUrl = ""
            , initialHash = flags.initialHash
            , supportsPointerEvents = flags.supportsPointerEvents
            , document = initialDoc
            , gridStep = Just 20
            , rotateStep = Just 90
            , snapDistance = Just 24.0
            , collisionMode = Nothing
            }

        ( initialStudio, studioCmd ) =
            Core.init config
                |> Tuple.mapFirst
                    (Core.setGizmoStyle Core.NoGizmo
                        -- Mouse: left-drag empty space pans, right-drag orbits.
                        -- Touch: one finger on empty space pans, two fingers orbit
                        -- (and pinch-zoom); the globe orbits too.
                        >> Core.setDragMode (Core.DragPartsOrPan Core.OneFingerPans)
                        >> Core.setTwoFingerOrbits True
                        -- Glue locks parts in a puzzle; free building may glue and unglue.
                        >> Core.setGlueEditable (free && not isViewerMode)
                        >> Core.setPasteEnabled ((free || not (List.isEmpty inventory)) && not isViewerMode)
                        >> Step.apply Stud
                    )

        initialModel =
            { studio = initialStudio
            , free = free
            , inventory = inventory
            , ldrawBase = flags.ldrawBase
            , machine = Machine.analyseMachine initialDoc initialStudio.viewport.partCache
            , playing = False
            , currentTime = 0.0
            , simulation =
                Simulation.init
                    { gearSpecs = Data.gearParts
                    , lodCache = EmbeddedParts.lodCache
                    , maxRpm = motorRpm
                    , initialRpm = motorRpm
                    , requestedMotorIndex = Nothing
                    }
            , animated = Animation.none
            , activeTab = FreeCatalog.BricksTab
            , paintColour = 14
            , search = emptySearch
            , helpOpen = False
            , menuOpen = False
            , windowWidth = 1280
            , windowHeight = 800
            , thumbnails = Dict.empty
            , globeDrag = Nothing
            , cameraShown = False
            , lastTapped = Nothing
            , toast = Nothing
            , toastCounter = 0
            , snapshotModal = Nothing
            , savedTwoFingerOrbits = Nothing
            , shareModal = Nothing
            , loadModal = Nothing
            , baseUrl = Maybe.withDefault "https://rakenna.palikkaharrastajat.fi/" flags.baseUrl
            , tidy = []
            , tidyOpen = False
            , stepSize = Stud
            , ringPart = Nothing
            , lastTap = Nothing
            , hintSeen = flags.hintSeen
            , coarsePointer = flags.coarsePointer
            , language = Maybe.map I18n.fromString flags.language |> Maybe.withDefault I18n.defaultLanguage
            , testApiEnabled = flags.testApiEnabled
            , hint = Nothing
            , hintCounter = 0
            , liveBroadcasting = False
            , liveRoomId = Nothing
            , liveWatchUrl = Nothing
            , liveViewerCount = 0
            , viewerRoom = parseViewerRoom flags.initialHash
            , viewerStatus =
                if parseViewerRoom flags.initialHash /= Nothing then
                    "connecting"

                else
                    ""
            , reverseParticipantRoom = rRoom
            , reverseStatus =
                if rRoom /= Nothing then
                    "connecting"

                else
                    ""
            , participantName = Maybe.withDefault "" flags.playerName
            , reverseHostRoom = rHostRoom
            , participants = Dict.empty
            , inspectedParticipant = Nothing
            , competition =
                Maybe.map
                    (\route ->
                        let
                            fresh =
                                Competition.init route.room route.role (Maybe.withDefault "" flags.playerName)
                        in
                        { fresh | hostKeyMissing = route.hostKeyMissing }
                    )
                    competitionRoute
            , reducedMotion = flags.reducedMotion
            , nowMillis = 0
            , motorSpeed = motorRpm
            , requestedMotorIndex = Nothing
            , motorHighlight = Nothing
            , motorHighlightCounter = 0
            , floorEnabled = True
            , gamepad = Gamepad.init
            , dockCursor = 0
            , lastSelectedIds = Set.empty
            , gamepadRepeat = Nothing
            , yButtonState = BuilderPad.yIdle
            }

        fetchViewportSize =
            Browser.Dom.getViewport
                |> Task.perform (\info -> WindowResized (round info.viewport.width) (round info.viewport.height))

        initialCmds =
            [ Cmd.map StudioMsg studioCmd
            , fetchViewportSize
            , requestDockThumbnails initialModel
            ]
                ++ (case rRoom of
                        Just _ ->
                            [ pushReverseSnapshotFor initialModel ]

                        Nothing ->
                            []
                   )
                ++ (case rHostRoom of
                        Just _ ->
                            [ Task.perform ReverseHostTick Time.now ]

                        Nothing ->
                            []
                   )
                ++ (if competitionRoute /= Nothing then
                        [ Task.perform CompetitionTick Time.now ]

                    else
                        []
                   )
    in
    ( withTechnicSettings (withTidy initialModel)
    , Cmd.batch initialCmds
    )


{-| Technic mode, derived from the model: on when the document holds a
motor-capable gear that `Technic.Machine` recognises, or when a puzzle's kit
lists a motor-capable gear part. Free building has no kit, so only the board's
gears count there.
-}
technicMode : Model -> Bool
technicMode model =
    not (List.isEmpty model.machine.gears)
        || List.any (\item -> isGearFile item.part) model.inventory


isGearFile : String -> Bool
isGearFile file =
    List.any (\spec -> spec.partFile == file && spec.motorCapable && spec.rotates) Data.gearParts


{-| The search box is empty (or only spaces), so the dock shows its tab.
-}
notSearching : Model -> Bool
notSearching model =
    PartSearch.normaliseQuery model.search.query == ""


{-| The parts the free dock lists: the tab's entries, or the search results while
a search is typed. Results are offered in the chosen colour like the tabs.
-}
freeEntries : Model -> List FreeCatalog.Entry
freeEntries model =
    if notSearching model then
        FreeCatalog.entriesFor model.activeTab

    else
        List.map (\part -> { file = part.file, name = part.description, description = part.description }) model.search.results


{-| The (file, colour) pairs the dock shows: the free entries in the paint colour
in free building, else the kit items.
-}
dockPairs : Model -> List ( String, Int )
dockPairs model =
    if model.free then
        List.map (\entry -> ( entry.file, model.paintColour )) (freeEntries model)

    else
        List.map (\item -> ( item.part, item.color )) model.inventory


{-| The search state for a query, with its matches when the library is loaded.
-}
searchState : String -> SearchIndex -> Search
searchState query index =
    { query = query
    , index = index
    , results =
        case index of
            Loaded library ->
                PartSearch.matching resultLimit query library.parts

            _ ->
                []
    }


emptySearch : Search
emptySearch =
    searchState "" NotLoaded


{-| The part library, fetched on first use: returns the index state and the
command that fetches it, if it has to.
-}
ensureLibrary : String -> SearchIndex -> ( SearchIndex, Cmd Msg )
ensureLibrary ldrawBase index =
    case index of
        NotLoaded ->
            ( Loading, PartIndex.fetch ldrawBase SearchLoaded )

        _ ->
            ( index, Cmd.none )


{-| Ask for the images of the parts in the dock that have none yet.
-}
requestDockThumbnails : Model -> Cmd Msg
requestDockThumbnails model =
    case thumbnailRequests (dockPairs model) model.thumbnails of
        [] ->
            Cmd.none

        requests ->
            Ports.requestThumbnails requests


{-| The thumbnails to ask the pipeline for: one per distinct (file, colour) in
the list that has none yet. `rgb` comes from the colour table the 3D view uses,
so the pictures match the parts on the canvas.
-}
thumbnailRequests : List ( String, Int ) -> Dict String Thumbnail -> List { file : String, color : Int, rgb : List Float }
thumbnailRequests items thumbnails =
    let
        addRequest ( file, color ) ( seen, acc ) =
            let
                key =
                    PartCard.thumbnailKey file color
            in
            if List.member key seen || Dict.member key thumbnails then
                ( seen, acc )

            else
                ( key :: seen
                , { file = file
                  , color = color
                  , rgb =
                        Colors.resolveColor color 16
                            |> (\c -> [ c.r, c.g, c.b ])
                  }
                    :: acc
                )
    in
    List.foldl addRequest ( [], [] ) items
        |> Tuple.second
        |> List.reverse


{-| The readable name of a kit item: the part's .dat title once the pipeline has
sent it ("Brick 2 x 4"), else the part number ("3001").
-}
kitItemName : Model -> PartKitItem -> String
kitItemName model item =
    case Dict.get (PartCard.thumbnailKey item.part item.color) model.thumbnails of
        Just thumb ->
            if String.isEmpty (String.trim thumb.title) then
                partNumber item.part

            else
                thumb.title

        Nothing ->
            partNumber item.part


partNumber : String -> String
partNumber file =
    String.replace ".dat" "" file


{-| A placed part's name: its Technic catalogue name when it has one, else the
title the pipeline sent, else its part number.
-}
placedName : Model -> String -> Int -> String
placedName model file color =
    case List.filter (\item -> item.file == file) Catalog.curatedParts of
        item :: _ ->
            item.name

        [] ->
            case Dict.get (PartCard.thumbnailKey file color) model.thumbnails of
                Just thumb ->
                    if String.isEmpty (String.trim thumb.title) then
                        partNumber file

                    else
                        thumb.title

                Nothing ->
                    partNumber file


{-| Remaining count for a specific kit item: its count less the unglued parts of
that file and colour on the board. A glued part is part of the puzzle, not drawn
from the kit, so it does not count.
-}
remainingForItem : Model -> PartKitItem -> Int
remainingForItem model item =
    let
        placed =
            Core.getPlacements model.studio
                |> List.filter (\p -> p.part == item.part && p.color == item.color && not (Core.isGlued p.id model.studio))
                |> List.length
    in
    max 0 (item.count - placed)


{-| Total remaining parts across the entire kit inventory.
-}
remainingCount : Model -> Int
remainingCount model =
    List.sum (List.map (remainingForItem model) model.inventory)


{-| The binary payload the address bar keeps for the build (see `Link`): the whole board
with its glue while free building, the fixed model when there is no catalog, else the
partially built set with its kit.
-}
liveHash : Model -> List Int
liveHash model =
    if model.free then
        Link.freeHash model.studio.document

    else if List.isEmpty model.inventory then
        Link.fixedModelHash model.studio.document

    else
        Link.partialSetHash model.studio.document model.inventory


{-| The default parts-set (or fixed-model) link for the current build: from free
building its glued parts stay on the board and the rest become the kit; from a parts
set its glued parts stay on the board and the full kit is offered in the dock; from
a fixed model all parts stay glued with no catalog.
-}
shareHash : Model -> List Int
shareHash model =
    if model.free then
        Link.freeShareHash model.studio.document

    else if List.isEmpty model.inventory then
        Link.fixedModelHash model.studio.document

    else
        Link.setShareHash model.studio.document model.inventory


{-| The hash to write after an update from `before` to `after`: the live hash
when the build changed (its document, its mode or its kit), else nothing. It
compares the models rather than reading the studio's events, so an edit that
emits no `DocumentChanged` (or a new one that forgets to) cannot leave the
address bar behind.
-}
hashFor : Model -> Model -> Maybe (List Int)
hashFor before after =
    if before.studio.document /= after.studio.document || before.free /= after.free || before.inventory /= after.inventory then
        Just (liveHash after)

    else
        Nothing


{-| Update the application model.
-}
update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        TestCommand payload ->
            runTestCommand payload model

        _ ->
            if competitionSetParticipant model && blockedInSetCompetition msg then
                ( model, Cmd.none )

            else
                updateUnblocked msg model


updateUnblocked : Msg -> Model -> ( Model, Cmd Msg )
updateUnblocked msg model =
    case msg of
        TestCommand payload ->
            runTestCommand payload model

        _ ->
            if closesShareModal msg model then
                ( syncKeyPause { model | shareModal = Nothing }, Cmd.none )

            else if closesLoadModal msg model then
                ( syncKeyPause { model | loadModal = Nothing }, Ports.closeQrScanner () )

            else if model.tidyOpen then
                updateTidying msg model

            else if closesSnapshot msg model then
                closeSnapshot model

            else if cameraModal model /= Nothing && isCanvasInput msg then
                updateCamera msg model

            else if closesRing msg model then
                ( { model | ringPart = Nothing }, Cmd.none )

            else
                updateApp msg model


{-| Escape closes the context ring before it deselects anything, so with the ring
open Escape only closes it. Not while the help list is open: that dialog takes
Escape first.
-}
closesRing : Msg -> Model -> Bool
closesRing msg model =
    case ( model.ringPart, msg ) of
        ( Just _, StudioMsg (Core.ViewportMsg (Viewport.KeyPressed keyEvent)) ) ->
            not model.helpOpen && ViewportShortcuts.closesDialog keyEvent

        _ ->
            False


{-| While the Tidy up preview is open editing is paused. Escape cancels, Apply
and Cancel act, and only camera, loading and layout messages pass through, so a
pointer press cannot start a drag and no key can edit the build.
-}
updateTidying : Msg -> Model -> ( Model, Cmd Msg )
updateTidying msg model =
    case msg of
        StudioMsg (Core.ViewportMsg (Viewport.KeyPressed keyEvent)) ->
            if ViewportShortcuts.closesDialog keyEvent then
                updateApp CancelTidy model

            else
                ( model, Cmd.none )

        CancelTidy ->
            updateApp msg model

        ApplyTidy ->
            updateApp msg model

        _ ->
            if passesWhileTidying msg then
                updateApp msg model

            else
                ( model, Cmd.none )


{-| The messages a Tidy up preview lets through: loading, layout, and the
camera's own controls (none of which edits the document).
-}
passesWhileTidying : Msg -> Bool
passesWhileTidying msg =
    case msg of
        StudioMsg (Core.ViewportMsg viewportEvent) ->
            case viewportEvent of
                Viewport.WindowResize _ _ ->
                    True

                Viewport.TopLevelLoaded _ _ ->
                    True

                Viewport.PartLoaded _ _ ->
                    True

                Viewport.FileContentReceived _ ->
                    True

                Viewport.FileLoadError _ ->
                    True

                Viewport.GeometryFlattened _ ->
                    True

                Viewport.GeometryFlattenFailed _ ->
                    True

                Viewport.AnimationFrame _ ->
                    True

                Viewport.Wheel _ ->
                    True

                Viewport.MouseMove _ _ ->
                    True

                Viewport.MouseUp _ _ ->
                    True

                Viewport.RotateCameraBy _ _ ->
                    True

                Viewport.StartHoldRotate _ _ ->
                    True

                Viewport.EndHoldRotate ->
                    True

                Viewport.FitView ->
                    True

                Viewport.ToggleWalkMode ->
                    True

                Viewport.SetViewPreset _ ->
                    True

                Viewport.SetRenderQuality _ ->
                    True

                Viewport.OrbitLightBy _ _ ->
                    True

                Viewport.KeyReleased _ ->
                    True

                Viewport.AllKeysReleased ->
                    True

                Viewport.DismissError ->
                    True

                Viewport.ContextMenuOpened ->
                    True

                _ ->
                    False

        StudioMsg (Core.GeometryFlattened _) ->
            True

        StudioMsg (Core.GeometryFlattenFailed _) ->
            True

        WindowResized _ _ ->
            True

        ThumbnailLoaded _ ->
            True

        Tick _ ->
            True

        GamepadUpdated _ ->
            True

        DismissToast _ ->
            True

        GlobePressed _ ->
            True

        GlobeMoved _ ->
            True

        GlobeReleased ->
            True

        ZoomTo _ ->
            True

        ZoomDone ->
            True

        ResetView ->
            True

        NoOp ->
            True

        _ ->
            False


{-| Stop the path tracer when the snapshot modal closes while it is still rendering.
-}
cancelSnapshotCmd : Maybe SnapshotModal.Model -> Cmd msg
cancelSnapshotCmd modal =
    case modal of
        Just rendering ->
            if SnapshotModal.isRendering rendering then
                Ports.cancelSnapshot ()

            else
                Cmd.none

        Nothing ->
            Cmd.none


{-| The snapshot modal shows as an integrated camera overlay over the live view
across every phase: framing, rendering, previewing the result, and error.
-}
cameraModal : Model -> Maybe SnapshotModal.Model
cameraModal model =
    model.snapshotModal


{-| Size of the 3D view in CSS pixels: it fills the window.
-}
cameraViewSize : Model -> { width : Int, height : Int }
cameraViewSize model =
    { width = model.windowWidth, height = model.windowHeight }


{-| Pointer and key input on the 3D view, which the camera overlay takes over.
-}
isCanvasInput : Msg -> Bool
isCanvasInput msg =
    case msg of
        StudioMsg (Core.ViewportMsg viewportMessage) ->
            case viewportMessage of
                Viewport.CanvasPressed _ _ ->
                    True

                Viewport.MouseButtonDown _ _ _ _ _ ->
                    True

                Viewport.MouseMove _ _ ->
                    True

                Viewport.MouseUp _ _ ->
                    True

                Viewport.DoubleClick _ _ ->
                    True

                Viewport.Wheel _ ->
                    True

                Viewport.TouchStart _ ->
                    True

                Viewport.TouchMove _ ->
                    True

                Viewport.TouchEnd _ ->
                    True

                Viewport.PointerTouchStart _ ->
                    True

                Viewport.PointerTouchMove _ ->
                    True

                Viewport.PointerTouchEnd _ ->
                    True

                Viewport.ContextMenuOpened ->
                    True

                Viewport.KeyPressed _ ->
                    True

                Viewport.KeyReleased _ ->
                    True

                _ ->
                    False

        _ ->
            False


{-| Input on the 3D view with the camera overlay open. While framing it only
moves the camera, as orbiting, zooming and panning do in the design view: the
viewport's events (clicks, part grabs, editing keys) are dropped, so nothing
is selected or edited. While rendering the view does not move, so the frame
stays on what is being rendered.
-}
updateCamera : Msg -> Model -> ( Model, Cmd Msg )
updateCamera msg model =
    case ( msg, model.snapshotModal ) of
        ( StudioMsg (Core.ViewportMsg viewportMessage), Just modal ) ->
            if SnapshotModal.isFraming modal then
                let
                    studio =
                        model.studio

                    prevOrbits =
                        studio.viewport.twoFingerOrbits

                    ( viewport, viewportCmd, _ ) =
                        Viewport.update viewportMessage (Viewport.setTwoFingerOrbits False studio.viewport)

                    restoredViewport =
                        case model.savedTwoFingerOrbits of
                            Just _ ->
                                viewport

                            Nothing ->
                                Viewport.setTwoFingerOrbits prevOrbits viewport
                in
                ( { model | studio = { studio | viewport = restoredViewport } }
                , Cmd.map viewportMsg viewportCmd
                )

            else
                ( model, Cmd.none )

        _ ->
            ( model, Cmd.none )


openSnapshot : Model -> Model
openSnapshot model =
    let
        prevOrbits =
            case model.savedTwoFingerOrbits of
                Just prev ->
                    Just prev

                Nothing ->
                    Just model.studio.viewport.twoFingerOrbits
    in
    { model
        | snapshotModal = Just (SnapshotModal.initFraming { filename = "brick-play-render.png" })
        , savedTwoFingerOrbits = prevOrbits
        , studio = Core.setTwoFingerOrbits False model.studio
        , ringPart = Nothing
    }


closeSnapshot : Model -> ( Model, Cmd Msg )
closeSnapshot model =
    let
        restoredStudio =
            case model.savedTwoFingerOrbits of
                Just prev ->
                    Core.setTwoFingerOrbits prev model.studio

                Nothing ->
                    model.studio
    in
    ( { model
        | snapshotModal = Nothing
        , savedTwoFingerOrbits = Nothing
        , studio = restoredStudio
      }
    , cancelSnapshotCmd model.snapshotModal
    )


{-| Escape closes an open snapshot modal before anything else sees the key, so
the editing keys and the layers underneath do not react as well.
-}
closesSnapshot : Msg -> Model -> Bool
closesSnapshot msg model =
    case ( model.snapshotModal, msg ) of
        ( Just _, StudioMsg (Core.ViewportMsg (Viewport.KeyPressed keyEvent)) ) ->
            ViewportShortcuts.closesDialog keyEvent

        _ ->
            False


{-| Escape closes an open share modal before anything else sees the key.
-}
closesShareModal : Msg -> Model -> Bool
closesShareModal msg model =
    case ( model.shareModal, msg ) of
        ( Just _, StudioMsg (Core.ViewportMsg (Viewport.KeyPressed keyEvent)) ) ->
            ViewportShortcuts.closesDialog keyEvent

        _ ->
            False


{-| Escape closes an open load modal before anything else sees the key.
-}
closesLoadModal : Msg -> Model -> Bool
closesLoadModal msg model =
    case ( model.loadModal, msg ) of
        ( Just _, StudioMsg (Core.ViewportMsg (Viewport.KeyPressed keyEvent)) ) ->
            ViewportShortcuts.closesDialog keyEvent

        _ ->
            False


{-| Run a message, then bring the derived state up to date (`settle`). The dock
asks for the pictures of its new parts when the parts it lists change.
-}
updateApp : Msg -> Model -> ( Model, Cmd Msg )
updateApp msg model =
    let
        ( stepped, cmd ) =
            step msg model

        -- A competition participant's board stays as it is outside building
        -- time, whichever path tried to edit it; only the server's own
        -- messages (`applyPayload`) replace it.
        ( next, guardCmd ) =
            setCompetitionGuard msg model lockedNext

        lockedNext =
            if competitionLocked model && not (isCompetitionMsg msg) && stepped.studio.document /= model.studio.document then
                let
                    steppedStudio =
                        stepped.studio
                in
                { stepped
                    | studio = { steppedStudio | document = model.studio.document }
                    , inventory = model.inventory
                }

            else
                stepped

        settled =
            settle model next

        dockCmd =
            if dockPairs model /= dockPairs settled then
                requestDockThumbnails settled

            else
                Cmd.none

        hashCmd =
            case hashFor model settled of
                Just hash ->
                    Ports.setUrlHash hash

                Nothing ->
                    Cmd.none

        liveCmd =
            if settled.liveBroadcasting then
                case hashFor model settled of
                    Just hash ->
                        Ports.pushLiveSnapshot hash

                    Nothing ->
                        Cmd.none

            else
                Cmd.none

        liveAnimationCmd =
            if settled.liveBroadcasting && model.playing /= settled.playing then
                Ports.pushLiveAnimation settled.playing

            else
                Cmd.none

        reverseSnapshotCmd =
            case settled.reverseParticipantRoom of
                Just _ ->
                    if
                        (hashFor model settled /= Nothing)
                            || (List.length (Core.getPlacements model.studio) /= List.length (Core.getPlacements settled.studio))
                            || (model.studio.viewport.camera /= settled.studio.viewport.camera)
                    then
                        pushReverseSnapshotFor settled

                    else
                        Cmd.none

                Nothing ->
                    Cmd.none

        -- A seated participant's edits go to the server (camera moves do not:
        -- only document changes count).
        competitionCmd =
            if
                not (isCompetitionMsg msg)
                    && competitionSeated settled
                    && not (competitionLocked settled)
                    && settled.studio.document
                    /= model.studio.document
            then
                competitionModelCmd False settled

            else
                Cmd.none

        ( hinted, hintCmd ) =
            withHint settled
    in
    ( hinted, Cmd.batch [ cmd, guardCmd, dockCmd, hashCmd, liveCmd, liveAnimationCmd, reverseSnapshotCmd, competitionCmd, hintCmd ] )


{-| Handle the opt-in dev browser bridge. `dragLDraw` projects world-space
points into the same canvas coordinates used by pointer events, then feeds those
events through `updateApp`/`Core.update` so acceptance tests exercise the normal
selection, drag, snap, collision, and drop path.
-}
runTestCommand : Decode.Value -> Model -> ( Model, Cmd Msg )
runTestCommand value model =
    let
        requestId =
            Decode.decodeValue (Decode.field "id" Decode.string) value
                |> Result.withDefault ""

        commandType =
            Decode.decodeValue (Decode.field "type" Decode.string) value
                |> Result.withDefault ""

        reply result =
            Ports.testReply
                (Encode.object
                    [ ( "id", Encode.string requestId )
                    , ( "result", result )
                    ]
                )

        failure message =
            Encode.object [ ( "error", Encode.string message ) ]

        pointField name =
            Decode.decodeValue (decodeTestPoint name) value

        coordinateField name =
            Decode.decodeValue (Decode.field name Decode.float) value

        shiftField =
            Decode.decodeValue (Decode.field "shift" Decode.bool) value
                |> Result.withDefault False

        mutatesDocument =
            List.member commandType [ "mouseDown", "mouseMove", "mouseUp", "dragLDraw" ]
    in
    if not model.testApiEnabled then
        ( model, reply (failure "The test bridge is disabled") )

    else if mutatesDocument && model.tidyOpen then
        ( model, reply (failure "Cannot send test input while the tidy preview is open") )

    else if mutatesDocument && model.snapshotModal /= Nothing then
        ( model, reply (failure "Cannot send test input while the snapshot modal is open") )

    else if mutatesDocument && model.shareModal /= Nothing then
        ( model, reply (failure "Cannot send test input while the share modal is open") )

    else if mutatesDocument && model.loadModal /= Nothing then
        ( model, reply (failure "Cannot send test input while the load modal is open") )

    else
        case commandType of
            "snapshot" ->
                ( model, reply (testSnapshot model) )

            "projectLDrawPoint" ->
                case pointField "point" of
                    Ok point ->
                        case projectLDrawPoint model point of
                            Just ( x, y ) ->
                                ( model, reply (encodeTestScreenPoint x y) )

                            Nothing ->
                                ( model, reply (failure "The point is outside the camera projection") )

                    Err error ->
                        ( model, reply (failure (Decode.errorToString error)) )

            "mouseDown" ->
                case ( coordinateField "x", coordinateField "y" ) of
                    ( Ok x, Ok y ) ->
                        let
                            ( next, cmd ) =
                                update
                                    (StudioMsg
                                        (Core.ViewportMsg
                                            (Viewport.CanvasPressed ( 0, 0 ) (Viewport.MouseButtonDown x y 0 shiftField False))
                                        )
                                    )
                                    model
                        in
                        ( next, Cmd.batch [ cmd, reply (testSnapshot next) ] )

                    _ ->
                        ( model, reply (failure "mouseDown requires numeric x and y") )

            "mouseMove" ->
                case ( coordinateField "x", coordinateField "y" ) of
                    ( Ok x, Ok y ) ->
                        let
                            ( next, cmd ) =
                                update (StudioMsg (Core.ViewportMsg (Viewport.MouseMove x y))) model
                        in
                        ( next, Cmd.batch [ cmd, reply (testSnapshot next) ] )

                    _ ->
                        ( model, reply (failure "mouseMove requires numeric x and y") )

            "mouseUp" ->
                case ( coordinateField "x", coordinateField "y" ) of
                    ( Ok x, Ok y ) ->
                        let
                            ( next, cmd ) =
                                update (StudioMsg (Core.ViewportMsg (Viewport.MouseUp x y))) model
                        in
                        ( next, Cmd.batch [ cmd, reply (testSnapshot next) ] )

                    _ ->
                        ( model, reply (failure "mouseUp requires numeric x and y") )

            "dragLDraw" ->
                case ( pointField "from", pointField "to" ) of
                    ( Ok fromPoint, Ok toPoint ) ->
                        testDragLDraw requestId fromPoint toPoint model

                    ( Err error, _ ) ->
                        ( model, reply (failure (Decode.errorToString error)) )

                    ( _, Err error ) ->
                        ( model, reply (failure (Decode.errorToString error)) )

            _ ->
                ( model, reply (failure ("Unknown test command: " ++ commandType)) )


{-| Project an LDraw-space point into canvas-local coordinates.
-}
projectLDrawPoint : Model -> Vec3 -> Maybe ( Float, Float )
projectLDrawPoint model point =
    Gizmo.project
        model.studio.viewport.camera
        model.studio.viewport.width
        model.studio.viewport.height
        (Gizmo.toRender point)


decodeTestPoint : String -> Decode.Decoder Vec3
decodeTestPoint name =
    Decode.field name
        (Decode.map3 Vec3.vec3
            (Decode.field "x" Decode.float)
            (Decode.field "y" Decode.float)
            (Decode.field "z" Decode.float)
        )


encodeTestScreenPoint : Float -> Float -> Encode.Value
encodeTestScreenPoint x y =
    Encode.object
        [ ( "x", Encode.float x )
        , ( "y", Encode.float y )
        ]


encodeTestVector : Vec3 -> Encode.Value
encodeTestVector vector =
    Encode.object
        [ ( "x", Encode.float (Vec3.getX vector) )
        , ( "y", Encode.float (Vec3.getY vector) )
        , ( "z", Encode.float (Vec3.getZ vector) )
        ]


testSnapshot : Model -> Encode.Value
testSnapshot model =
    let
        placementValue placement =
            let
                connections =
                    Connectivity.extractPartConnectivity placement.part (testResolvedLines model)
                        |> .connections
                        |> List.map
                            (\connection ->
                                Encode.object
                                    [ ( "id", Encode.int connection.id )
                                    , ( "localPosition", encodeTestVector connection.localPosition )
                                    , ( "normal", encodeTestVector connection.normal )
                                    ]
                            )
            in
            Encode.object
                [ ( "id", Encode.int placement.id )
                , ( "part", Encode.string placement.part )
                , ( "position", encodeTestVector (Mat4.transform placement.matrix (Vec3.vec3 0 0 0)) )
                , ( "glued", Encode.bool (Core.isGlued placement.id model.studio) )
                , ( "connections", Encode.list identity connections )
                ]

        snapValue =
            case model.studio.activeSnap of
                Just snap ->
                    Encode.object
                        [ ( "draggedPointId", Encode.int snap.draggedPoint.id )
                        , ( "draggedLocalPosition", encodeTestVector snap.draggedPoint.localPosition )
                        , ( "targetPlacementId", Encode.int snap.targetPlacementId )
                        , ( "targetPointId", Encode.int snap.targetPoint.pointId )
                        , ( "targetWorldPosition", encodeTestVector snap.targetWorldPosition )
                        , ( "distance", Encode.float snap.distance )
                        ]

                Nothing ->
                    Encode.null
    in
    Encode.object
        [ ( "mainPlacements", Encode.list placementValue (Document.mainPlacements model.studio.document) )
        , ( "selection", Encode.list Encode.int (Set.toList model.studio.selection) )
        , ( "viewport"
          , Encode.object
                [ ( "width", Encode.int model.studio.viewport.width )
                , ( "height", Encode.int model.studio.viewport.height )
                ]
          )
        , ( "dragging", Encode.bool (model.studio.drag /= Nothing) )
        , ( "activeSnap", snapValue )
        , ( "collidingPlacements", Encode.list Encode.int (Set.toList model.studio.collidingPlacements) )
        ]


testResolvedLines : Model -> String -> Maybe (List LDrawLine)
testResolvedLines model name =
    case Dict.get name model.studio.viewport.partCache of
        Just (Resolve.Loaded lines) ->
            Just lines

        _ ->
            Nothing


testDragLDraw : String -> Vec3 -> Vec3 -> Model -> ( Model, Cmd Msg )
testDragLDraw requestId fromPoint toPoint model =
    case ( projectLDrawPoint model fromPoint, projectLDrawPoint model toPoint ) of
        ( Just ( startX, startY ), Just ( endX, endY ) ) ->
            let
                pressEvent =
                    Viewport.CanvasPressed ( 0, 0 ) (Viewport.MouseButtonDown startX startY 0 False False)

                ( pressed, pressCmd ) =
                    update (StudioMsg (Core.ViewportMsg pressEvent)) model

                ( moved, moveCmd ) =
                    update (StudioMsg (Core.ViewportMsg (Viewport.MouseMove endX endY))) pressed

                preview =
                    testSnapshot moved

                ( released, releaseCmd ) =
                    update (StudioMsg (Core.ViewportMsg (Viewport.MouseUp endX endY))) moved

                result =
                    Encode.object
                        [ ( "projectedFrom", encodeTestScreenPoint startX startY )
                        , ( "projectedTo", encodeTestScreenPoint endX endY )
                        , ( "preview", preview )
                        , ( "final", testSnapshot released )
                        ]

                reply =
                    Ports.testReply
                        (Encode.object
                            [ ( "id", Encode.string requestId )
                            , ( "result", result )
                            ]
                        )
            in
            ( released, Cmd.batch [ pressCmd, moveCmd, releaseCmd, reply ] )

        _ ->
            ( model
            , Ports.testReply
                (Encode.object
                    [ ( "id", Encode.string requestId )
                    , ( "result", Encode.object [ ( "error", Encode.string "A drag point is outside the camera projection" ) ] )
                    ]
                )
            )


{-| The first-selection hint: the first time a part is selected, and the hint
has not been seen in this browser, it shows in the top-left bar for five seconds
and is remembered as seen. Any selection counts, however it was made.
-}
withHint : Model -> ( Model, Cmd Msg )
withHint model =
    if model.hintSeen || Set.isEmpty model.studio.selection then
        ( model, Cmd.none )

    else
        let
            id =
                model.hintCounter + 1
        in
        ( { model | hintSeen = True, hint = Just id, hintCounter = id }
        , Cmd.batch
            [ Ports.rememberHintSeen ()
            , Process.sleep 5000 |> Task.perform (\_ -> HideHint id)
            ]
        )


{-| Whether a part is being dragged across the build (not just pressed): the
drag has moved since it started.
-}
partDragged : Model -> Bool
partDragged model =
    case model.studio.drag of
        Just drag ->
            drag.start /= drag.lastPoint

        Nothing ->
            False


{-| The ring closes when its part stops being the whole selection (a click
elsewhere, a different part, Tab, a deletion), when a part is dragged, and when
the Tidy up preview or the menu opens.
-}
ringClosed : Model -> Model
ringClosed model =
    let
        clearedTap =
            if partDragged model then
                { model | lastTap = Nothing }

            else
                model
    in
    case clearedTap.ringPart of
        Just id ->
            if clearedTap.tidyOpen || clearedTap.menuOpen || partDragged clearedTap || Set.isEmpty clearedTap.studio.selection then
                { clearedTap | ringPart = Nothing }

            else if Set.member id clearedTap.studio.selection then
                clearedTap

            else if Core.shiftHeld clearedTap.studio then
                case Set.toList clearedTap.studio.selection of
                    nextId :: _ ->
                        { clearedTap | ringPart = Just nextId }

                    [] ->
                        { clearedTap | ringPart = Nothing }

            else
                { clearedTap | ringPart = Nothing }

        Nothing ->
            clearedTap


{-| Brings the derived state in line with what a message just did. A changed
document is analysed again for its gears, and the machine comes to rest. Then
Technic mode sets the studio's gear alignment and drag settling, and a machine
that is no longer Technic stops.
-}
settle : Model -> Model -> Model
settle before after =
    let
        edited =
            after.studio.document.submodels /= before.studio.document.submodels

        -- A part's geometry arriving can change what the build check can see.
        partsArrived =
            Dict.size before.studio.viewport.partCache /= Dict.size after.studio.viewport.partCache

        analysed =
            if edited then
                { after | machine = Machine.analyseMachineWithMotor after.requestedMotorIndex after.studio.document after.studio.viewport.partCache }

            else
                after

        rested =
            if edited || (not (technicMode analysed) && (analysed.playing || analysed.currentTime /= 0)) then
                stopForEdit analysed

            else
                analysed

        -- Mid-drag the document changes on every move, so the check waits for the drop.
        checked =
            if (edited || partsArrived) && after.studio.drag == Nothing then
                withTidy rested

            else
                rested

        unshifted =
            if before.studio.drag /= Nothing && checked.studio.drag == Nothing && Core.shiftHeld checked.studio then
                { checked | studio = Core.setShiftHeld False checked.studio }

            else
                checked
    in
    withTechnicSettings (rememberSelection (ringClosed unshifted))


rememberSelection : Model -> Model
rememberSelection model =
    if Set.isEmpty model.studio.selection then
        model

    else
        { model | lastSelectedIds = model.studio.selection }


{-| The Tidy up plan for the studio's document: what `Studio.Health` would move.
Empty when the build is healthy.
-}
tidyPlan : Core.Model -> List Health.Fix
tidyPlan studio =
    let
        document =
            studio.document

        cache =
            studio.viewport.partCache

        glued =
            Document.gluedIds document
    in
    Health.plan cache document glued (Health.check cache document glued)


withTidy : Model -> Model
withTidy model =
    { model | tidy = tidyPlan model.studio }


{-| Technic mode turns on gear alignment (a meshing gear turns its axle line so
the teeth interlock). Drag settling is off in both modes so parts keep their plane height.
-}
withTechnicSettings : Model -> Model
withTechnicSettings model =
    let
        technic =
            technicMode model
    in
    { model
        | studio =
            model.studio
                |> Core.setGearAlignment technic
                |> Core.setDragSettles False
    }


{-| An edit puts the machine back at rest: paused, at time 0, nothing animated,
so every part is drawn by the static scene again.
-}
stopForEdit : Model -> Model
stopForEdit model =
    { model
        | playing = False
        , currentTime = 0
        , simulation =
            model.simulation
                |> Simulation.setTime 0
                |> Simulation.setRequestedMotorIndex model.requestedMotorIndex
                |> Simulation.setMotorSpeed model.motorSpeed
        , animated = Animation.none
    }


{-| Play from rest analyses the current document for the turning gears and
their meshes; resuming a pause keeps the analysis and the clock.
-}
startPlaying : Model -> Model
startPlaying model =
    if model.currentTime > 0 then
        { model | playing = True }

    else
        let
            prepSim =
                model.simulation
                    |> Simulation.setTime 0
                    |> Simulation.setRequestedMotorIndex model.requestedMotorIndex
                    |> Simulation.setMotorSpeed model.motorSpeed

            ( simulation, _ ) =
                Simulation.analyse
                    { lines = Document.toLines model.studio.document
                    , cache = model.studio.viewport.partCache
                    }
                    prepSim

            gears =
                simulation.gearGraph
                    |> Maybe.map (.instances >> Array.toList)
                    |> Maybe.withDefault []
        in
        { model
            | playing = True
            , simulation = Simulation.setTime 0 simulation
            , animated =
                let
                    turning =
                        Simulation.rotatingGearIds simulation
                in
                Animation.rotating turning
                    (Placements.gearSources model.studio.document gears)
                    (Placements.partSources model.studio.document (Simulation.drivenPartsFor turning simulation))
        }


{-| Handle one message, without the derived-state bookkeeping of `updateApp`.
-}
step : Msg -> Model -> ( Model, Cmd Msg )
step msg model =
    case msg of
        TestCommand _ ->
            ( model, Cmd.none )

        StudioMsg studioMsg ->
            if model.viewerRoom /= Nothing || competitionLocked model || competitionWatching model then
                let
                    ( nextStudio, studioCmd, _ ) =
                        Core.update studioMsg model.studio
                in
                -- In viewer mode, keep document locked to what the broadcaster sent
                ( { model | studio = { nextStudio | document = model.studio.document } }
                , Cmd.map StudioMsg studioCmd
                )

            else
                let
                    ( nextStudio, studioCmd, events ) =
                        Core.update studioMsg model.studio

                    portCmds =
                        handleCoreEvents events

                    nextModel =
                        { model | studio = nextStudio }
                in
                List.foldl applyEvent
                    ( nextModel
                    , Cmd.batch [ Cmd.map StudioMsg studioCmd, portCmds ]
                    )
                    events

        TogglePlay ->
            -- Outside Technic mode there is no machine, so Space is unbound.
            -- In viewer mode, the animation is driven by the broadcaster.
            if model.viewerRoom /= Nothing || not (technicMode model) then
                ( model, Cmd.none )

            else if model.playing then
                ( { model | playing = False }, Cmd.none )

            else
                ( startPlaying model, Cmd.none )

        ToggleMotorDirection ->
            let
                newSpeed =
                    if model.motorSpeed == 0 then
                        motorRpm

                    else
                        -model.motorSpeed

                newSim =
                    model.simulation
                        |> Simulation.setMotorSpeed newSpeed
                        |> Simulation.setTime model.currentTime
            in
            ( { model
                | motorSpeed = newSpeed
                , simulation = newSim
              }
            , Cmd.none
            )

        SetMotorSpeed speed ->
            let
                newSim =
                    model.simulation
                        |> Simulation.setMotorSpeed speed
                        |> Simulation.setTime model.currentTime
            in
            ( { model
                | motorSpeed = speed
                , simulation = newSim
              }
            , Cmd.none
            )

        SetMotorGear maybeGid ->
            let
                nextCounter =
                    model.motorHighlightCounter + 1

                machine =
                    Machine.analyseMachineWithMotor maybeGid model.studio.document model.studio.viewport.partCache

                maybePlacementId =
                    maybeGid
                        |> Maybe.andThen
                            (\gid ->
                                Dict.get gid (Placements.gearSources model.studio.document machine.gears)
                            )

                currentStudio =
                    model.studio

                newStudio =
                    case maybePlacementId of
                        Just pid ->
                            { currentStudio | selection = Set.singleton pid }

                        Nothing ->
                            currentStudio

                baseModel =
                    { model
                        | requestedMotorIndex = maybeGid
                        , motorHighlight = maybeGid
                        , motorHighlightCounter = nextCounter
                        , machine = machine
                        , simulation = Simulation.setRequestedMotorIndex maybeGid model.simulation
                        , studio = newStudio
                    }

                highlightCmd =
                    Process.sleep 3000
                        |> Task.perform (\_ -> ClearMotorHighlight nextCounter)
            in
            if model.playing then
                ( startPlaying (stopForEdit baseModel), highlightCmd )

            else
                ( baseModel, highlightCmd )

        ClearMotorHighlight counter ->
            if model.motorHighlightCounter == counter then
                let
                    clearedStudio =
                        case model.motorHighlight of
                            Just gid ->
                                case Dict.get gid (Placements.gearSources model.studio.document model.machine.gears) of
                                    Just pid ->
                                        if model.studio.selection == Set.singleton pid then
                                            let
                                                s =
                                                    model.studio
                                            in
                                            { s | selection = Set.empty }

                                        else
                                            model.studio

                                    Nothing ->
                                        model.studio

                            Nothing ->
                                model.studio
                in
                ( { model
                    | motorHighlight = Nothing
                    , studio = clearedStudio
                  }
                , Cmd.none
                )

            else
                ( model, Cmd.none )

        AddPart item ->
            if remainingForItem model item <= 0 then
                ( model, Cmd.none )

            else
                placePart item.part item.color (kitItemName model item) model

        AddFreePart part ->
            placePart part.file part.color part.name model

        SetFreeTab tab ->
            ( { model | activeTab = tab, dockCursor = 0 }, Cmd.none )

        SetPaintColour colour ->
            let
                ( nextModel, cmd ) =
                    -- A set competition's parts keep their kit colours.
                    if Core.hasSelection model.studio && not (competitionSetParticipant model) then
                        runCore (Core.recolorSelection colour) model

                    else
                        ( model, Cmd.none )
            in
            ( { nextModel | paintColour = colour }, cmd )

        SearchInput query ->
            let
                ( index, loadCmd ) =
                    ensureLibrary model.ldrawBase model.search.index
            in
            ( { model | search = searchState query index, dockCursor = 0 }, loadCmd )

        SearchOpened ->
            let
                ( index, loadCmd ) =
                    ensureLibrary model.ldrawBase model.search.index
            in
            ( { model | search = searchState model.search.query index }, loadCmd )

        SearchLoaded result ->
            let
                index =
                    case result of
                        Ok library ->
                            Loaded library

                        Err _ ->
                            Failed "the part library could not be fetched"
            in
            ( { model | search = searchState model.search.query index }, Cmd.none )

        ToggleGlue ->
            runCore (\studio -> Core.setGlued (not (Core.selectionGlued studio)) studio) model

        Undo ->
            runCore Core.undo model

        Redo ->
            runCore Core.redo model

        Delete ->
            runCore Core.deleteSelection model

        Cut ->
            runCore Core.cutSelection model

        Copy ->
            runCore (\s -> ( Core.copySelection s, Cmd.none, [] )) model

        Paste ->
            runCore Core.pasteClipboard model

        Duplicate ->
            if model.free then
                runCore Core.duplicateSelection model

            else
                ( model, Cmd.none )

        ToggleGroupLock ->
            runCore Core.toggleGroupLock model

        Group ->
            runCore Core.groupSelection model

        Ungroup ->
            runCore Core.explodeSelection model

        TurnSelection direction ->
            runCore (Core.turnSelected direction) model

        RaiseSelection ->
            runCore Core.raiseSelected model

        LowerSelection ->
            runCore Core.lowerSelected model

        Clear ->
            if model.free then
                runCore (Core.resetDocument Document.empty) model

            else
                -- A puzzle keeps its glued parts.
                runCore Core.clearUnglued model

        MoveSelection direction ->
            step (StudioMsg (Core.NudgeSelection (StudioShortcuts.Nudge { direction = direction, fine = False }))) model

        SetStepSize size ->
            ( { model | stepSize = size, studio = Step.apply size model.studio }
            , Cmd.none
            )

        ToggleBitDrag ->
            let
                active =
                    Core.fineMove model.studio

                nextStep =
                    if active then
                        Stud

                    else
                        Bit

                nextStudio =
                    model.studio
                        |> Step.apply nextStep
            in
            ( { model | stepSize = nextStep, studio = nextStudio }
            , Cmd.none
            )

        OpenRing id ->
            openRing id model

        CloseRing ->
            ( { model | ringPart = Nothing }, Cmd.none )

        SelectNeighbour backwards ->
            runCore (Core.selectNeighbour { backwards = backwards }) model

        TapTimed x y millis ->
            tapTimed x y millis model

        HideHint id ->
            ( if model.hint == Just id then
                { model | hint = Nothing }

              else
                model
            , Cmd.none
            )

        ToggleRealistic ->
            let
                nextQuality =
                    case Core.renderQuality model.studio of
                        Style.Draft ->
                            Style.Realistic

                        Style.Realistic ->
                            Style.Draft
            in
            ( { model | studio = Core.setRenderQuality nextQuality model.studio }
            , Cmd.none
            )

        ToggleFloor ->
            ( { model | floorEnabled = not model.floorEnabled }, Cmd.none )

        CaptureSnapshot ->
            if model.viewerRoom /= Nothing then
                ( model, Cmd.none )

            else
                -- The camera overlay frames the live view, so no preview is captured.
                ( openSnapshot model, Cmd.none )

        SnapshotRender ->
            case model.snapshotModal of
                Just rawModal ->
                    let
                        modal =
                            syncModalMotion model rawModal

                        shader =
                            Just (SnapshotModal.shaderToString (SnapshotModal.getShader modal))

                        dims =
                            SnapshotModal.effectiveDimensions modal

                        animConfig =
                            SnapshotModal.getAnimation modal

                        filename =
                            SnapshotModal.effectiveFilename modal

                        -- An animation follows `snapshotAnimationPlan`. A still draws the
                        -- gears that turn from the simulation at the current time, with
                        -- their static copies hidden.
                        ( hiddenSources, baseExtraTriangles, animation ) =
                            case animConfig of
                                Just cfg ->
                                    let
                                        plan =
                                            snapshotAnimationPlan model cfg
                                    in
                                    ( plan.hiddenSources
                                    , plan.baseExtraTriangles
                                    , Just
                                        { frames = cfg.frames
                                        , durationSeconds = cfg.durationSeconds
                                        , samplesPerPixel = cfg.samplesPerPixel
                                        , framesExtraTriangles = plan.framesExtraTriangles
                                        }
                                    )

                                Nothing ->
                                    let
                                        ( sim, anim ) =
                                            activeSimulationForAnimation model
                                    in
                                    if Set.isEmpty anim.gears then
                                        ( (activeAnimated model).sources, snapshotTriangles model, Nothing )

                                    else
                                        ( anim.sources, Simulation.snapshotTrianglesFor anim.gears sim, Nothing )

                        viewportToUse =
                            if Set.isEmpty hiddenSources then
                                model.studio.viewport

                            else
                                Viewport.setHiddenSources hiddenSources model.studio.viewport

                        output =
                            SnapshotModal.frameOutputSize (cameraViewSize model) modal
                    in
                    ( { model | snapshotModal = Just (SnapshotModal.startCameraRendering (cameraViewSize model) modal) }
                    , Ports.captureRender
                        (Viewport.snapshotFrameRequest
                            { filename = filename
                            , extraTriangles = baseExtraTriangles
                            , crop = SnapshotModal.frameRect (cameraViewSize model) modal
                            , shader = shader
                            , width = output.width
                            , height = output.height
                            , timeBudgetMs = Just dims.timeBudgetMs
                            , animation = animation
                            }
                            viewportToUse
                        )
                    )

                Nothing ->
                    ( model, Cmd.none )

        SnapshotInteraction interaction ->
            let
                updatedModal =
                    model.snapshotModal
                        |> Maybe.map (SnapshotModal.handleInteraction interaction)
                        |> Maybe.map
                            (\modal ->
                                case interaction of
                                    SnapshotModal.SelectOutputMode SnapshotModal.ModeAnimation ->
                                        syncModalMotion model modal

                                    _ ->
                                        modal
                            )
            in
            ( { model | snapshotModal = updatedModal }
            , Cmd.none
            )

        SnapshotSetAspect aspect ->
            ( { model | snapshotModal = Maybe.map (SnapshotModal.setAspect aspect) model.snapshotModal }
            , Cmd.none
            )

        SnapshotReframe ->
            ( { model | snapshotModal = Maybe.map (SnapshotModal.reframe >> syncModalMotion model) model.snapshotModal }
            , Cmd.none
            )

        SnapshotReady payload ->
            ( { model | snapshotModal = Maybe.map (SnapshotModal.setReady payload) model.snapshotModal }
            , Cmd.none
            )

        SnapshotProgress progress ->
            ( { model | snapshotModal = Maybe.map (SnapshotModal.setProgressValue progress) model.snapshotModal }
            , Cmd.none
            )

        SnapshotFailed message ->
            ( { model | snapshotModal = Maybe.map (SnapshotModal.setFailed message) model.snapshotModal }
            , Cmd.none
            )

        SnapshotSave payload ->
            ( { model | snapshotModal = Maybe.map SnapshotModal.markSaved model.snapshotModal }
            , Ports.saveSnapshot payload
            )

        SnapshotClose ->
            closeSnapshot model

        FitView ->
            let
                ( nextStudio, studioCmd ) =
                    Core.fitView model.studio
            in
            ( { model | studio = nextStudio }, Cmd.map StudioMsg studioCmd )

        DownloadIo ->
            let
                ldrText =
                    LDraw.Writer.writeDocument (Core.getDocument model.studio)
            in
            ( model, Ports.downloadStudioIo { filename = "model.io", ldrText = ldrText } )

        Tick delta ->
            let
                simModel =
                    if model.playing then
                        let
                            newTime =
                                model.currentTime + delta / 1000.0
                        in
                        { model
                            | currentTime = newTime
                            , simulation = Simulation.setTime newTime model.simulation
                        }

                    else
                        model

                dtSec =
                    min 0.05 (delta / 1000.0)
            in
            tickGamepad dtSec simModel

        GlobePressed point ->
            ( { model
                | globeDrag =
                    Just
                        (CameraGlobe.startDragWithLight
                            model.studio.viewport.camera
                            (Core.lightDirection model.studio)
                            point
                        )
              }
            , Cmd.none
            )

        GlobeMoved point ->
            case model.globeDrag of
                Just drag ->
                    let
                        ( ( azimuthDelta, elevationDelta ), nextDrag ) =
                            CameraGlobe.moveDrag drag point

                        moveMsg =
                            case CameraGlobe.dragTarget drag of
                                CameraGlobe.LightTarget ->
                                    Viewport.OrbitLightBy azimuthDelta elevationDelta

                                CameraGlobe.CameraTarget ->
                                    Viewport.RotateCameraBy azimuthDelta elevationDelta
                    in
                    update (viewportMsg moveMsg)
                        { model | globeDrag = Just nextDrag }

                Nothing ->
                    ( model, Cmd.none )

        GlobeReleased ->
            let
                released =
                    { model | globeDrag = Nothing }
            in
            case model.globeDrag of
                Just drag ->
                    case CameraGlobe.dragTarget drag of
                        CameraGlobe.LightTarget ->
                            case
                                Core.lightDirection model.studio
                                    |> Maybe.andThen (\dir -> CameraGlobe.releaseLightDrag dir drag)
                            of
                                Just ( azimuthDelta, elevationDelta ) ->
                                    update (viewportMsg (Viewport.OrbitLightBy azimuthDelta elevationDelta)) released

                                Nothing ->
                                    ( released, Cmd.none )

                        CameraGlobe.CameraTarget ->
                            case CameraGlobe.releaseDrag model.studio.viewport.camera drag of
                                Just ( azimuthDelta, elevationDelta ) ->
                                    update (viewportMsg (Viewport.RotateCameraBy azimuthDelta elevationDelta)) released

                                Nothing ->
                                    ( released, Cmd.none )

                Nothing ->
                    ( released, Cmd.none )

        ZoomTo level ->
            update (viewportMsg (Viewport.Wheel (CameraGlobe.wheelDeltaForZoom model.studio.viewport.camera level))) model

        ZoomDone ->
            ( model, Task.attempt (\_ -> NoOp) (Browser.Dom.blur CameraGlobe.zoomSliderId) )

        ResetView ->
            let
                ( fitted, fitCmd ) =
                    update FitView model
            in
            ( fitted
            , Cmd.batch [ fitCmd, Task.attempt (\_ -> NoOp) (Browser.Dom.blur CameraGlobe.resetButtonId) ]
            )

        ToggleCameraPanel ->
            ( { model
                | cameraShown = not model.cameraShown
                , ringPart =
                    if model.cameraShown then
                        model.ringPart

                    else
                        Nothing
              }
            , Cmd.none
            )

        ToggleHelp ->
            let
                open =
                    not model.helpOpen
            in
            ( syncKeyPause { model | helpOpen = open, menuOpen = False }, Cmd.none )

        OpenTidy ->
            if List.isEmpty model.tidy then
                ( model, Cmd.none )

            else
                ( syncKeyPause
                    { model
                        | tidyOpen = True
                        , menuOpen = False
                        , studio = Core.setPreview model.tidy model.studio
                    }
                , requestTidyTitles model
                )

        CancelTidy ->
            ( syncKeyPause { model | tidyOpen = False, studio = Core.setPreview [] model.studio }, Cmd.none )

        ApplyTidy ->
            let
                ( studio, studioCmd, events ) =
                    Core.applyFixes model.tidy model.studio
            in
            ( syncKeyPause { model | tidyOpen = False, studio = studio }
            , Cmd.batch [ Cmd.map StudioMsg studioCmd, handleCoreEvents events ]
            )

        ToggleMenu ->
            ( syncKeyPause { model | menuOpen = not model.menuOpen && not model.helpOpen }, Cmd.none )

        CloseMenu ->
            ( syncKeyPause { model | menuOpen = False }, Cmd.none )

        SetLanguage lang ->
            ( syncKeyPause { model | language = lang, menuOpen = False }
            , Ports.storeLanguage (I18n.toString lang)
            )

        OpenShareModal ->
            let
                initialKind =
                    ShareModal.defaultKind
                        { free = model.free
                        , hasInventory = not (List.isEmpty model.inventory)
                        }
            in
            ( syncKeyPause { model | menuOpen = False, shareModal = Just (ShareModal.init initialKind) }
            , Task.map2 (\zone posix -> ShareModalMsg (ShareModal.SetClock zone posix)) Time.here Time.now
                |> Task.perform identity
            )

        CloseShareModal ->
            ( syncKeyPause { model | shareModal = Nothing }
            , Cmd.none
            )

        OpenLoadModal ->
            if not (canLoadBuild model) then
                ( syncKeyPause { model | loadModal = Nothing }, Cmd.none )

            else
                ( syncKeyPause { model | menuOpen = False, loadModal = Just { pasteText = "", pasteError = Nothing } }
                , Cmd.none
                )

        CloseLoadModal ->
            ( syncKeyPause { model | loadModal = Nothing }
            , Ports.closeQrScanner ()
            )

        LoadPasteChanged textVal ->
            if not (canLoadBuild model) then
                ( syncKeyPause { model | loadModal = Nothing }, Cmd.none )

            else
                ( { model | loadModal = Just { pasteText = textVal, pasteError = Nothing } }
                , Cmd.none
                )

        SubmitLoadPaste ->
            if not (canLoadBuild model) then
                ( syncKeyPause { model | loadModal = Nothing }, Cmd.none )

            else
                let
                    raw =
                        model.loadModal |> Maybe.map .pasteText |> Maybe.withDefault ""
                in
                applyLoadInput raw model

        RequestLoadClipboard ->
            if not (canLoadBuild model) then
                ( syncKeyPause { model | loadModal = Nothing }, Cmd.none )

            else
                ( model, Ports.readClipboard () )

        LoadClipboardReceived raw ->
            if not (canLoadBuild model) then
                ( syncKeyPause { model | loadModal = Nothing }, Cmd.none )

            else if String.isEmpty (String.trim raw) then
                ( syncKeyPause { model | loadModal = Just { pasteText = raw, pasteError = Just (BuildLoad.clipboardEmptyMessage model.language) } }
                , Cmd.none
                )

            else
                applyLoadInput raw { model | loadModal = Just { pasteText = raw, pasteError = Nothing } }

        LoadClipboardFailed reason ->
            if not (canLoadBuild model) then
                ( syncKeyPause { model | loadModal = Nothing }, Cmd.none )

            else
                let
                    currentText =
                        model.loadModal |> Maybe.map .pasteText |> Maybe.withDefault ""
                in
                ( syncKeyPause { model | loadModal = Just { pasteText = currentText, pasteError = Just (BuildLoad.clipboardErrorMessage model.language reason) } }
                , Cmd.none
                )

        OpenLoadQrScanner ->
            if not (canLoadBuild model) then
                ( syncKeyPause { model | loadModal = Nothing }, Cmd.none )

            else
                ( model, Ports.openQrScanner () )

        LoadQrScanned raw ->
            if not (canLoadBuild model) then
                ( syncKeyPause { model | loadModal = Nothing }, Cmd.none )

            else
                case QrShare.parseScannedForPlay raw of
                    Ok hash ->
                        applyLoadInput hash { model | loadModal = Just { pasteText = hash, pasteError = Nothing } }

                    Err reason ->
                        let
                            currentText =
                                model.loadModal |> Maybe.map .pasteText |> Maybe.withDefault ""
                        in
                        ( syncKeyPause { model | loadModal = Just { pasteText = currentText, pasteError = Just (qrRejectionMessage model.language reason) } }
                        , Cmd.none
                        )

        LoadQrFailed err ->
            if not (canLoadBuild model) then
                ( syncKeyPause { model | loadModal = Nothing }, Cmd.none )

            else
                let
                    currentText =
                        model.loadModal |> Maybe.map .pasteText |> Maybe.withDefault ""
                in
                ( syncKeyPause { model | loadModal = Just { pasteText = currentText, pasteError = Just err } }
                , Cmd.none
                )

        RequestLoadFile ->
            if not (canLoadBuild model) then
                ( syncKeyPause { model | loadModal = Nothing }, Cmd.none )

            else
                ( model, Ports.requestFileUpload () )

        LoadFileReceived raw ->
            if not (canLoadBuild model) then
                ( syncKeyPause { model | loadModal = Nothing }, Cmd.none )

            else
                applyLoadInput raw model

        LoadFileError err ->
            if not (canLoadBuild model) then
                ( syncKeyPause { model | loadModal = Nothing }, Cmd.none )

            else
                let
                    currentText =
                        model.loadModal |> Maybe.map .pasteText |> Maybe.withDefault ""
                in
                ( syncKeyPause { model | loadModal = Just { pasteText = currentText, pasteError = Just err } }
                , Cmd.none
                )

        SelectShareKind kind ->
            ( { model
                | shareModal =
                    Maybe.map
                        (\sm ->
                            { sm
                                | selected = kind
                                , copied = False
                                , copiedParticipant = False
                                , copiedHost = False
                                , reverseSharing =
                                    if kind == ShareModal.LivePreview || kind == ShareModal.Game then
                                        False

                                    else
                                        sm.reverseSharing
                            }
                        )
                        model.shareModal
              }
            , Cmd.none
            )

        CopyShareUrl ->
            case model.shareModal of
                Just sm ->
                    case sm.selected of
                        ShareModal.LivePreview ->
                            let
                                url =
                                    ShareModal.computeUrlWithLive model.baseUrl sm.selected model.free model.studio.document model.inventory model.liveWatchUrl
                            in
                            ( { model | shareModal = Just { sm | copied = True } }
                            , Cmd.batch
                                [ Ports.copyTextToClipboard url
                                , Process.sleep 2500 |> Task.perform (\_ -> DismissShareCopied)
                                ]
                            )

                        _ ->
                            let
                                payload =
                                    ShareModal.payloadFor sm.selected model.free model.studio.document model.inventory
                            in
                            ( { model | shareModal = Just { sm | copied = True } }
                            , Cmd.batch
                                [ Ports.copyToClipboard payload
                                , Process.sleep 2500 |> Task.perform (\_ -> DismissShareCopied)
                                ]
                            )

                Nothing ->
                    ( model, Cmd.none )

        DismissShareCopied ->
            ( { model | shareModal = Maybe.map (\sm -> { sm | copied = False, copiedParticipant = False, copiedHost = False }) model.shareModal }
            , Cmd.none
            )

        ToggleReverseSharing ->
            ( { model | shareModal = Maybe.map (ShareModal.update ShareModal.ToggleReverseSharing) model.shareModal }
            , Cmd.none
            )

        ToggleShareQr ->
            ( { model | shareModal = Maybe.map (ShareModal.update ShareModal.ToggleQr) model.shareModal }
            , Cmd.none
            )

        ShareModalMsg subMsg ->
            ( { model | shareModal = Maybe.map (ShareModal.update subMsg) model.shareModal }
            , Cmd.none
            )

        CopyParticipantUrl ->
            case model.shareModal of
                Just sm ->
                    let
                        url =
                            ShareModal.computeReverseParticipantUrl model.baseUrl sm.reverseRoomId sm.selected model.free model.studio.document model.inventory
                    in
                    ( { model | shareModal = Just { sm | copiedParticipant = True } }
                    , Cmd.batch
                        [ Ports.copyTextToClipboard url
                        , Process.sleep 2500 |> Task.perform (\_ -> DismissShareCopied)
                        ]
                    )

                Nothing ->
                    case model.reverseHostRoom of
                        Just roomId ->
                            let
                                url =
                                    ShareModal.computeReverseParticipantUrl model.baseUrl roomId ShareModal.PartsSet model.free model.studio.document model.inventory

                                toastMsg =
                                    case model.language of
                                        Fi ->
                                            "Osallistujan linkki kopioitu leikepöydälle"

                                        En ->
                                            "Participant link copied to clipboard"

                                ( toastModel, toastCmd ) =
                                    showToast toastMsg model
                            in
                            ( toastModel
                            , Cmd.batch
                                [ Ports.copyTextToClipboard url
                                , toastCmd
                                ]
                            )

                        Nothing ->
                            ( model, Cmd.none )

        CopyHostUrl ->
            case model.shareModal of
                Just sm ->
                    let
                        url =
                            ShareModal.computeReverseHostUrl model.baseUrl sm.reverseRoomId
                    in
                    ( { model | shareModal = Just { sm | copiedHost = True } }
                    , Cmd.batch
                        [ Ports.copyTextToClipboard url
                        , Process.sleep 2500 |> Task.perform (\_ -> DismissShareCopied)
                        ]
                    )

                Nothing ->
                    ( model, Cmd.none )

        ShareEditableModel ->
            if model.free then
                copyShareHash (Link.editableHash model.studio.document) model

            else
                ( model, Cmd.none )

        SharePartsSet ->
            if model.free then
                copyShareHash (Link.freeShareHash model.studio.document) model

            else if List.isEmpty model.inventory then
                ( model, Cmd.none )

            else
                copyShareHash (Link.setShareHash model.studio.document model.inventory) model

        ShareFixedModel ->
            if model.free || List.isEmpty model.inventory then
                copyShareHash (Link.fixedModelHash model.studio.document) model

            else
                ( model, Cmd.none )

        ToggleBroadcast ->
            if model.liveBroadcasting then
                ( { model | liveBroadcasting = False, liveRoomId = Nothing, liveWatchUrl = Nothing, liveViewerCount = 0 }
                , Ports.stopBroadcast ()
                )

            else
                ( model, Ports.startBroadcast () )

        BroadcastStarted { roomId, watchUrl } ->
            let
                snapshotBytes =
                    liveHash model
            in
            ( { model
                | liveBroadcasting = True
                , liveRoomId = Just roomId
                , liveWatchUrl = Just watchUrl
              }
            , Cmd.batch
                [ Ports.pushLiveSnapshot snapshotBytes
                , Ports.pushLiveAnimation model.playing
                ]
            )

        BroadcastStopped ->
            ( { model | liveBroadcasting = False, liveRoomId = Nothing, liveWatchUrl = Nothing, liveViewerCount = 0 }
            , Cmd.none
            )

        BroadcastViewersChanged count ->
            ( { model | liveViewerCount = count }, Cmd.none )

        BroadcastError err ->
            showToast err model

        LiveSnapshotReceived bytes ->
            case HashPayload.decodeBytes bytes of
                Just payload ->
                    let
                        doc =
                            if model.viewerRoom /= Nothing then
                                List.foldl (\p acc -> Document.setGlued True p.id acc)
                                    payload.document
                                    (Document.placements payload.document)

                            else
                                payload.document

                        ( resetStudio, studioCmd, _ ) =
                            Core.resetDocument doc model.studio

                        updatedStudio =
                            resetStudio
                                |> Core.setGlueEditable False
                                |> Core.clearSelection
                    in
                    ( { model | studio = updatedStudio }
                    , Cmd.map StudioMsg studioCmd
                    )

                Nothing ->
                    ( model, Cmd.none )

        LiveAnimationReceived playing ->
            if playing then
                if technicMode model then
                    ( startPlaying model, Cmd.none )

                else
                    ( model, Cmd.none )

            else
                ( { model | playing = False }, Cmd.none )

        LiveStatusChanged status ->
            ( { model | viewerStatus = status }, Cmd.none )

        ReverseStatusChanged status ->
            let
                cmd =
                    if status == "live" && model.reverseParticipantRoom /= Nothing then
                        pushReverseSnapshotFor model

                    else
                        Cmd.none
            in
            ( { model | reverseStatus = status }, cmd )

        ReverseParticipantUpdated data ->
            let
                participant =
                    { id = data.id
                    , name = data.name
                    , bytes = data.bytes
                    , thumbnail = data.thumbnail
                    , brickCount = data.brickCount
                    , lastSeen = data.lastSeen
                    , status = "connected"
                    , disconnectedAt = Nothing
                    }

                newParticipants =
                    Dict.insert data.id participant model.participants

                newModel =
                    { model
                        | participants = newParticipants
                        , nowMillis = max model.nowMillis data.lastSeen
                    }
            in
            if model.inspectedParticipant == Just data.id then
                case HashPayload.decodeBytes data.bytes of
                    Just payload ->
                        let
                            doc =
                                List.foldl (\p acc -> Document.setGlued True p.id acc)
                                    payload.document
                                    (Document.placements payload.document)

                            ( resetStudio, studioCmd, _ ) =
                                Core.resetDocument doc model.studio

                            updatedStudio =
                                resetStudio
                                    |> Core.setGlueEditable False
                                    |> Core.clearSelection
                        in
                        ( { newModel | studio = updatedStudio }
                        , Cmd.map StudioMsg studioCmd
                        )

                    Nothing ->
                        ( newModel, Cmd.none )

            else
                ( newModel, Cmd.none )

        ReverseParticipantLeft id ->
            case Dict.get id model.participants of
                Just p ->
                    let
                        discTime =
                            case p.disconnectedAt of
                                Just t ->
                                    t

                                Nothing ->
                                    if model.nowMillis > 0 then
                                        model.nowMillis

                                    else
                                        p.lastSeen

                        updated =
                            { p | status = "disconnected", disconnectedAt = Just discTime }
                    in
                    ( { model | participants = Dict.insert id updated model.participants }
                    , case p.disconnectedAt of
                        Just _ ->
                            Cmd.none

                        Nothing ->
                            Task.perform (\posix -> ReverseParticipantLeftAt id (Time.posixToMillis posix)) Time.now
                    )

                Nothing ->
                    ( model, Cmd.none )

        ReverseParticipantLeftAt id now ->
            case Dict.get id model.participants of
                Just p ->
                    let
                        updated =
                            { p | status = "disconnected", disconnectedAt = Just (Maybe.withDefault now p.disconnectedAt) }
                    in
                    ( { model
                        | participants = Dict.insert id updated model.participants
                        , nowMillis = max model.nowMillis now
                      }
                    , Cmd.none
                    )

                Nothing ->
                    ( model, Cmd.none )

        ReverseHostTick posix ->
            let
                now =
                    Time.posixToMillis posix

                updatedParticipants =
                    Dict.foldl
                        (\k p acc ->
                            if p.status == "disconnected" then
                                let
                                    discAt =
                                        case p.disconnectedAt of
                                            Just t ->
                                                t

                                            Nothing ->
                                                now
                                in
                                if now - discAt >= 60000 then
                                    acc

                                else
                                    Dict.insert k { p | disconnectedAt = Just discAt } acc

                            else
                                Dict.insert k p acc
                        )
                        Dict.empty
                        model.participants

                newInspected =
                    case model.inspectedParticipant of
                        Just inspectedId ->
                            if Dict.member inspectedId updatedParticipants then
                                Just inspectedId

                            else
                                Nothing

                        Nothing ->
                            Nothing
            in
            ( { model
                | nowMillis = now
                , participants = updatedParticipants
                , inspectedParticipant = newInspected
              }
            , Cmd.none
            )

        CompetitionEvent value ->
            case Decode.decodeValue BuildGame.eventDecoder value of
                Ok event ->
                    competitionEvent event model
                        |> andThenSpotlight

                Err _ ->
                    ( model, Cmd.none )

        CompetitionClock serverTime posix ->
            let
                local =
                    Time.posixToMillis posix
            in
            competitionTick local
                { model | competition = Maybe.map (\c -> { c | clockOffset = serverTime - local }) model.competition }
                |> andThenSpotlight

        CompetitionTick posix ->
            competitionTick (Time.posixToMillis posix) model
                |> andThenSpotlight

        NameDraftChanged draft ->
            ( mapCompetition (\c -> { c | nameDraft = draft }) model, Cmd.none )

        SubmitName ->
            case Maybe.andThen (\c -> BuildGame.sanitizeName c.nameDraft) model.competition of
                Just name ->
                    ( mapCompetition (\c -> { c | nameDraft = name, status = Competition.Connecting }) model
                    , competitionCommand "setName" [ ( "name", Encode.string name ) ]
                    )

                Nothing ->
                    ( model, Cmd.none )

        KickSeat seat ->
            ( mapCompetition (\c -> { c | confirmKick = Just seat }) model, Cmd.none )

        ConfirmKick (Just seat) ->
            ( mapCompetition (\c -> { c | confirmKick = Nothing }) model
            , competitionCommand "kick" [ ( "seat", Encode.int seat ) ]
            )

        ConfirmKick Nothing ->
            ( mapCompetition (\c -> { c | confirmKick = Nothing }) model, Cmd.none )

        StartNow ->
            ( model, competitionCommand "startNow" [] )

        EndNow ->
            ( model, competitionCommand "endNow" [] )

        ExtendTime ->
            case model.competition of
                Just c ->
                    if Competition.extendState model.nowMillis c == Competition.ExtendEnabled then
                        ( model, competitionCommand "extend" [ ( "minutes", Encode.int Competition.extendMinutes ) ] )

                    else
                        ( model, Cmd.none )

                Nothing ->
                    ( model, Cmd.none )

        ToggleRemote ->
            ( mapCompetition (\c -> { c | remoteOpen = not c.remoteOpen, moreOpen = False }) model, Cmd.none )

        ToggleMoreActions ->
            ( mapCompetition (\c -> { c | moreOpen = not c.moreOpen, remoteOpen = False }) model, Cmd.none )

        SetStageView stageView ->
            ( model, hostStageCmd model [ ( "view", Encode.string (CompetitionStage.viewName stageView) ) ] )

        PinSpotlight seat ->
            ( model
            , hostStageCmd model
                [ ( "spotlightSeat", Maybe.map Encode.int seat |> Maybe.withDefault Encode.null ) ]
            )

        StepSpotlight direction ->
            case model.competition of
                Just c ->
                    case CompetitionStage.neighbour direction (Competition.featured model.nowMillis c) (Competition.sortedSeats c) of
                        Just seat ->
                            ( model, hostStageCmd model [ ( "spotlightSeat", Encode.int seat ) ] )

                        Nothing ->
                            ( model, Cmd.none )

                Nothing ->
                    ( model, Cmd.none )

        SetSpotlightInterval ms ->
            ( model, hostStageCmd model [ ( "intervalMs", Encode.int ms ) ] )

        SetNamesShown shown ->
            case model.competition of
                Just c ->
                    if Competition.isHost c then
                        ( model, competitionCommand "setNamesShown" [ ( "shown", Encode.bool shown ) ] )

                    else
                        ( model, Cmd.none )

                Nothing ->
                    ( model, Cmd.none )

        SpotlightSpin delta ->
            spotlightSpin delta model

        ExportMpd ->
            case model.competition of
                Just c ->
                    ( model, exportMpdCmd model.language c )

                Nothing ->
                    ( model, Cmd.none )

        ExportContactSheet ->
            case model.competition of
                Just c ->
                    ( model, contactSheetCmd model.language c )

                Nothing ->
                    ( model, Cmd.none )

        TogglePresentation ->
            let
                on =
                    Maybe.map (not << .presentation) model.competition |> Maybe.withDefault False
            in
            mapCompetition (\c -> { c | presentation = on, inspected = Nothing }) model
                |> syncSpotlight
                |> withCmd
                    (Cmd.batch
                        [ competitionCommand "fullscreen" [ ( "on", Encode.bool on ) ]
                        , Browser.Dom.getViewport
                            |> Task.perform (\info -> WindowResized (round info.viewport.width) (round info.viewport.height))
                        ]
                    )

        ExitPresentation ->
            mapCompetition (\c -> { c | presentation = False }) model
                |> syncSpotlight
                |> withCmd (competitionCommand "fullscreen" [ ( "on", Encode.bool False ) ])

        InspectSeat Nothing ->
            ( mapCompetition (\c -> { c | inspected = Nothing }) model, Cmd.none )

        InspectSeat (Just seat) ->
            case model.competition |> Maybe.andThen (\c -> Dict.get seat c.seats) of
                Just seatView ->
                    showReadOnlyBuild seatView.bytes (mapCompetition (\c -> { c | inspected = Just seat, spotlightShown = Nothing }) model)

                Nothing ->
                    ( model, Cmd.none )

        CreateCompetition ->
            case model.shareModal of
                Just sm ->
                    case ShareModal.createCommand (shareBuild model) sm of
                        Just command ->
                            ( { model | shareModal = Just (ShareModal.update ShareModal.GameCreating sm) }
                            , Ports.competitionCommand command
                            )

                        Nothing ->
                            ( model, Cmd.none )

                Nothing ->
                    ( model, Cmd.none )

        CopyText url ->
            let
                ( toasted, toastCmd ) =
                    showToast
                        (case model.language of
                            Fi ->
                                "Linkki kopioitu"

                            En ->
                                "Link copied"
                        )
                        model
            in
            ( toasted, Cmd.batch [ Ports.copyTextToClipboard url, toastCmd ] )

        InspectParticipant maybeId ->
            case maybeId of
                Just id ->
                    let
                        modelWithInspect =
                            { model | inspectedParticipant = Just id }
                    in
                    case Dict.get id model.participants of
                        Just p ->
                            case HashPayload.decodeBytes p.bytes of
                                Just payload ->
                                    let
                                        doc =
                                            List.foldl (\pl acc -> Document.setGlued True pl.id acc)
                                                payload.document
                                                (Document.placements payload.document)

                                        ( resetStudio, studioCmd, _ ) =
                                            Core.resetDocument doc model.studio

                                        updatedStudio =
                                            resetStudio
                                                |> Core.setGlueEditable False
                                                |> Core.clearSelection
                                    in
                                    ( { modelWithInspect | studio = updatedStudio }
                                    , Cmd.map StudioMsg studioCmd
                                    )

                                Nothing ->
                                    ( modelWithInspect, Cmd.none )

                        Nothing ->
                            ( modelWithInspect, Cmd.none )

                Nothing ->
                    ( { model | inspectedParticipant = Nothing }, Cmd.none )

        RemoveParticipant id ->
            let
                newParticipants =
                    Dict.remove id model.participants

                newInspected =
                    if model.inspectedParticipant == Just id then
                        Nothing

                    else
                        model.inspectedParticipant
            in
            ( { model
                | participants = newParticipants
                , inspectedParticipant = newInspected
              }
            , Ports.dropReverseParticipant id
            )

        LiveError err ->
            showToast err model

        DismissToast id ->
            if Maybe.map .id model.toast == Just id then
                ( { model | toast = Nothing }, Cmd.none )

            else
                ( model, Cmd.none )

        MenuPicked action ->
            -- The menu closes, then the chosen message runs as if its button were pressed.
            let
                ( next, cmd ) =
                    update action (syncKeyPause { model | menuOpen = False })
            in
            ( syncKeyPause next, cmd )

        NoOp ->
            ( model, Cmd.none )

        WindowResized w h ->
            -- The viewport projects picks and gizmo handles through its own
            -- size, so it must track the canvas, not keep its 800×600 default.
            update (viewportMsg (Viewport.WindowResize w h)) { model | windowWidth = w, windowHeight = h }

        ThumbnailLoaded { file, color, url, title } ->
            ( { model
                | thumbnails =
                    Dict.insert (PartCard.thumbnailKey file color) { url = url, title = title } model.thumbnails
              }
            , Cmd.none
            )

        GamepadUpdated raw ->
            handleGamepadUpdate raw model


{-| Show a temporary toast message for 3 seconds.
-}
showToast : String -> Model -> ( Model, Cmd Msg )
showToast message model =
    let
        nextId =
            model.toastCounter + 1
    in
    ( { model
        | toast = Just { message = message, id = nextId }
        , toastCounter = nextId
      }
    , Process.sleep 3000 |> Task.perform (\_ -> DismissToast nextId)
    )


{-| Copy a share link payload to the clipboard, close the menu and show a toast.
-}
copyShareHash : List Int -> Model -> ( Model, Cmd Msg )
copyShareHash hash model =
    let
        nextId =
            model.toastCounter + 1
    in
    ( { model
        | menuOpen = False
        , toast = Just { message = I18n.linkCopied model.language, id = nextId }
        , toastCounter = nextId
      }
    , Cmd.batch
        [ Ports.copyToClipboard hash
        , Process.sleep 3000 |> Task.perform (\_ -> DismissToast nextId)
        ]
    )


{-| Put a dock part into the studio: a Technic part on the shared axle line, next
to the selection (`Technic.Placement`), anything else on a free ground spot
clear of every piece already placed.
-}
placePart : String -> Int -> String -> Model -> ( Model, Cmd Msg )
placePart file color name model =
    if competitionLocked model || competitionWatching model then
        ( model, Cmd.none )

    else
        placePartNow file color name model


placePartNow : String -> Int -> String -> Model -> ( Model, Cmd Msg )
placePartNow file color name model =
    let
        ( nextStudio, studioCmd, events ) =
            case Placement.targetFor file model.studio of
                Placement.AtPlacement matrix ->
                    Core.addPartAt file color matrix model.studio

                Placement.OnGround spot ->
                    Core.addPart file color spot model.studio

        nextModel =
            { model | studio = nextStudio, lastTapped = Just name }
    in
    ( nextModel
    , Cmd.batch [ Cmd.map StudioMsg studioCmd, handleCoreEvents events ]
    )


{-| Active animation state when machine is running in Technic mode.
-}
activeAnimated : Model -> Animation.Animated
activeAnimated model =
    if technicMode model && Animation.isAnimating { playing = model.playing, currentTime = model.currentTime } then
        model.animated

    else
        Animation.none


{-| What a snapshot animation shows: a machine whose motor turns something on
screen runs it in front of a still camera (`MotorMotion`); anything else turns
a full 360° in front of the camera (`TurntableMotion`).
-}
type SnapshotMotion
    = MotorMotion
    | TurntableMotion


{-| How a snapshot animation of the model is drawn:

  - `motion`: `MotorMotion` exactly when some gear will turn in the frames,
    that is when the animated gear set of `activeSimulationForAnimation` is not
    empty. That set holds the gears in the motor's train that have a mesh and
    an unglued main-model placement, so a fixed (glued) build, gears inside a
    submodel, gears whose parts have not loaded, or a machine without a
    motor-capable gear give `TurntableMotion`. A stopped motor (speed 0) still
    gives `MotorMotion`: its frames run at `motorRpm` (`snapshotFrameStart`).
  - `framesExtraTriangles`: for a motor, the turning gears and driven parts at
    each of the `frames` poses (`snapshotFrameTime`); `Nothing` for a
    turntable.
  - `hiddenSources`: the placements whose static copies are hidden because
    the frames draw them (motor), or those `snapshotViewport` hides
    (turntable).
  - `baseExtraTriangles`: triangles drawn in every frame on top of the static
    scene: none for a motor, `snapshotTriangles` for a turntable.

-}
snapshotAnimationPlan :
    Model
    -> { a | frames : Int, simulatedSeconds : Float }
    ->
        { motion : SnapshotMotion
        , framesExtraTriangles : Maybe (List (List Float))
        , hiddenSources : Set.Set Int
        , baseExtraTriangles : List Float
        }
snapshotAnimationPlan model cfg =
    let
        ( sim, anim ) =
            activeSimulationForAnimation model
    in
    if Set.isEmpty anim.gears then
        { motion = TurntableMotion
        , framesExtraTriangles = Nothing
        , hiddenSources = (activeAnimated model).sources
        , baseExtraTriangles = snapshotTriangles model
        }

    else
        let
            totalFrames =
                max 1 cfg.frames

            frame =
                snapshotFrameSimulation model sim

            frameTrianglesFor i =
                Simulation.snapshotTrianglesFor anim.gears
                    (Simulation.setTime (SnapshotModal.frameTime frame.startTime cfg i) frame.simulation)
        in
        { motion = MotorMotion
        , framesExtraTriangles = Just (List.map frameTrianglesFor (List.range 0 (totalFrames - 1)))
        , hiddenSources = anim.sources
        , baseExtraTriangles = []
        }


{-| What the snapshot modal's animation options see for the current model:
`AnimTurntable` when no gear turns, or `AnimMotor` with the cycle time and
speeds of the rendered motor frames (`snapshotAnimationPlan`).
-}
snapshotModalMotion : Model -> SnapshotModal.AnimMotion
snapshotModalMotion model =
    let
        ( sim, anim ) =
            activeSimulationForAnimation model
    in
    if Set.isEmpty anim.gears then
        SnapshotModal.AnimTurntable

    else
        let
            frame =
                snapshotFrameSimulation model sim

            motorCycle =
                case Simulation.motionCycle anim.gears frame.simulation of
                    Just cycle ->
                        SnapshotModal.motorCycle frame.rpm cycle

                    Nothing ->
                        SnapshotModal.motorCycle frame.rpm { motorTurns = Nothing, maxSpeedRatio = 1 }
        in
        SnapshotModal.AnimMotor motorCycle


{-| Prepare the simulation, start time, and clamped positive RPM used for
snapshot motor frames and modal cycle calculation.
-}
snapshotFrameSimulation : Model -> Simulation.Model -> { simulation : Simulation.Model, startTime : Float, rpm : Float }
snapshotFrameSimulation model sim =
    let
        ( speedOverride, startTime ) =
            snapshotFrameStart { motorSpeed = model.motorSpeed, currentTime = model.currentTime }

        simulation =
            case speedOverride of
                Just overrideRpm ->
                    Simulation.setMotorSpeed overrideRpm sim

                Nothing ->
                    sim

        rpm =
            speedOverride
                |> Maybe.withDefault model.motorSpeed
                |> abs
                |> min sim.maxRpm
    in
    { simulation = simulation
    , startTime = startTime
    , rpm = rpm
    }


{-| Refresh the snapshot modal's motion info when rendering or framing an
animation so still snapshots do not trigger machine cycle analysis.
-}
syncModalMotion : Model -> SnapshotModal.Model -> SnapshotModal.Model
syncModalMotion model modal =
    case SnapshotModal.getMode modal of
        SnapshotModal.ModeAnimation ->
            SnapshotModal.setAnimMotion (snapshotModalMotion model) modal

        SnapshotModal.ModeStill ->
            modal


{-| The animation kind a snapshot of the current model gets (see
`snapshotAnimationPlan`).
-}
snapshotAnimationMotion : Model -> SnapshotMotion
snapshotAnimationMotion model =
    if Set.isEmpty (Tuple.second (activeSimulationForAnimation model)).gears then
        TurntableMotion

    else
        MotorMotion


{-| Simulation time of frame `i` of a snapshot animation with `totalFrames`
frames. The animation covers `simulatedSeconds` of motor time from `startTime`,
so frame 0 is the pose on screen and slow motion advances time more slowly.
-}
snapshotFrameTime : { startTime : Float, simulatedSeconds : Float, totalFrames : Int } -> Int -> Float
snapshotFrameTime cfg i =
    SnapshotModal.frameTime cfg.startTime { frames = cfg.totalFrames, simulatedSeconds = cfg.simulatedSeconds } i


{-| Where the frames of a snapshot animation start: a motor speed override
(`Nothing` keeps the simulation's speed) and the start time. A running motor
starts at the current time, so frame 0 matches the screen. A stopped motor
would not turn at all, so the frames use the default `motorRpm` from time 0,
where the gears sit at the angle shown on screen.
-}
snapshotFrameStart : { motorSpeed : Float, currentTime : Float } -> ( Maybe Float, Float )
snapshotFrameStart { motorSpeed, currentTime } =
    if motorSpeed == 0 then
        ( Just motorRpm, 0 )

    else
        ( Nothing, currentTime )


{-| Simulation model and animated state for animation rendering: if the machine
is already running, reuse current simulation and animation. Otherwise analyze
the current document and machine so motors/gears turn in snapshot animation frames.
-}
activeSimulationForAnimation : Model -> ( Simulation.Model, Animation.Animated )
activeSimulationForAnimation model =
    if not (Set.isEmpty model.animated.gears) then
        ( model.simulation, model.animated )

    else
        let
            prepSim =
                model.simulation
                    |> Simulation.setTime model.currentTime
                    |> Simulation.setRequestedMotorIndex model.requestedMotorIndex
                    |> Simulation.setMotorSpeed model.motorSpeed

            ( simulation, _ ) =
                Simulation.analyse
                    { lines = Document.toLines model.studio.document
                    , cache = model.studio.viewport.partCache
                    }
                    prepSim

            gears =
                simulation.gearGraph
                    |> Maybe.map (.instances >> Array.toList)
                    |> Maybe.withDefault []

            turning =
                Simulation.rotatingGearIds simulation
        in
        ( simulation
        , Animation.rotating turning
            (Placements.gearSources model.studio.document gears)
            (Placements.partSources model.studio.document (Simulation.drivenPartsFor turning simulation))
        )


{-| The viewport model for snapshots: hides animated sources so turning gears
are rendered only by simulation triangles rather than being doubled.
-}
snapshotViewport : Model -> Viewport.Model
snapshotViewport model =
    let
        animated =
            activeAnimated model
    in
    if Set.isEmpty animated.sources then
        model.studio.viewport

    else
        Viewport.setHiddenSources animated.sources model.studio.viewport


{-| The gears and driven parts drawn turning in the snapshot: only in Technic
mode, where the machine has a simulation to draw.
-}
snapshotTriangles : Model -> List Float
snapshotTriangles model =
    let
        animated =
            activeAnimated model
    in
    if Set.isEmpty animated.gears then
        []

    else
        Simulation.snapshotTrianglesFor animated.gears model.simulation


{-| Open the context ring on the part under a canvas point (a double-click). Empty
canvas opens nothing.
-}
openRingAt : Float -> Float -> Model -> ( Model, Cmd Msg )
openRingAt x y model =
    case pickedAt x y model of
        Just id ->
            openRing id model

        Nothing ->
            ( model, Cmd.none )


{-| Which part is under a canvas point, including a gear's axle hole.
-}
pickedAt : Float -> Float -> Model -> Maybe Int
pickedAt x y model =
    Viewport.pickBodyPoint x y model.studio.viewport
        |> Maybe.map .source


{-| Open the ring on a part: the part becomes the explicit selection, and the
hint (if it is still due) is put away and remembered as seen.
-}
openRing : Int -> Model -> ( Model, Cmd Msg )
openRing id model =
    if List.any (\p -> p.id == id) (Core.getPlacements model.studio) then
        let
            ( studio, studioCmd, events ) =
                if Set.member id model.studio.selection then
                    ( model.studio, Cmd.none, [] )

                else
                    Core.update (Core.SelectOnly id) model.studio
        in
        ( { model
            | studio = studio
            , ringPart = Just id
            , cameraShown = False
            , lastTap = Nothing
            , hint = Nothing
            , hintSeen = True
          }
        , Cmd.batch
            [ Cmd.map StudioMsg studioCmd
            , handleCoreEvents events
            , if model.hintSeen then
                Cmd.none

              else
                Ports.rememberHintSeen ()
            ]
        )

    else
        ( model, Cmd.none )


{-| Two taps close in time and place are a double-tap: the second opens the ring
on the part it lands on (or the part the first tap hit, if the camera glided it
toward the centre between the two taps). Taps arrive with their time in
milliseconds (`TapTimed`).
-}
tapTimed : Float -> Float -> Int -> Model -> ( Model, Cmd Msg )
tapTimed x y millis model =
    let
        isDouble previous =
            millis
                - previous.millis
                <= doubleTapMillis
                && ((x - previous.x) ^ 2 + (y - previous.y) ^ 2 <= doubleTapPixels ^ 2)

        hitPart =
            case pickedAt x y model of
                Just id ->
                    Just id

                Nothing ->
                    case Set.toList model.studio.selection of
                        [ id ] ->
                            Just id

                        _ ->
                            Nothing

        here =
            Just { x = x, y = y, millis = millis, part = hitPart }
    in
    case model.lastTap of
        Just previous ->
            if isDouble previous then
                case previous.part of
                    Just id ->
                        openRing id { model | lastTap = Nothing }

                    Nothing ->
                        openRingAt x y { model | lastTap = Nothing }

            else
                ( { model | lastTap = here }, Cmd.none )

        Nothing ->
            ( { model | lastTap = here }, Cmd.none )


{-| The longest gap, in milliseconds, between the taps of a double-tap.
-}
doubleTapMillis : Int
doubleTapMillis =
    350


{-| How far, in pixels, the second tap of a double-tap may land from the first.
-}
doubleTapPixels : Float
doubleTapPixels =
    30


{-| Where the ring anchors: the screen rectangle of the part's bounding box (the
projection of its eight corners), or `Nothing` while the part is off screen or
behind the eye.
-}
partScreenRect : Model -> Int -> Maybe Ring.Rect
partScreenRect model id =
    let
        selectedIds =
            if Set.member id model.studio.selection then
                model.studio.selection

            else
                Set.singleton id

        placements =
            Core.getPlacements model.studio
                |> List.filter (\p -> Set.member p.id selectedIds)

        cornersFor placed =
            boxCorners (Core.partBox placed.part model.studio)
                |> List.map (\corner -> Gizmo.toRender (Mat4.transform placed.matrix corner))

        allCorners =
            List.concatMap cornersFor placements
    in
    if List.isEmpty placements then
        Nothing

    else
        Ring.screenRect
            model.studio.viewport.camera
            model.studio.viewport.width
            model.studio.viewport.height
            allCorners


{-| The eight corners of a part's local box (LDraw).
-}
boxCorners : { min : Vec3, max : Vec3 } -> List Vec3
boxCorners box =
    let
        xs =
            [ Vec3.getX box.min, Vec3.getX box.max ]

        ys =
            [ Vec3.getY box.min, Vec3.getY box.max ]

        zs =
            [ Vec3.getZ box.min, Vec3.getZ box.max ]
    in
    List.concatMap
        (\x ->
            List.concatMap (\y -> List.map (\z -> Vec3.vec3 x y z) zs) ys
        )
        xs


{-| The screen areas the context ring keeps clear of when it can: the top-left
toolbar row, the 130 px dock band along the bottom, and, on a wide window, the
camera globe in the bottom-right corner.
-}
ringAvoid : Model -> List Ring.Rect
ringAvoid model =
    let
        width =
            toFloat model.windowWidth

        height =
            toFloat model.windowHeight

        topToolbar =
            { left = 0, top = 0, right = width, bottom = 12 + 44 }

        dock =
            { left = 0, top = height - 12 - 130, right = width, bottom = height }

        globe =
            { left = width - 12 - 200, top = height - 12 - 200, right = width, bottom = height }
    in
    if isNarrow model then
        [ topToolbar, dock ]

    else
        [ topToolbar, dock, globe ]


syncKeyPause : Model -> Model
syncKeyPause model =
    { model | studio = Core.setHelpVisible (model.helpOpen || model.menuOpen || model.tidyOpen || model.shareModal /= Nothing || model.loadModal /= Nothing) model.studio }


canLoadBuild : Model -> Bool
canLoadBuild model =
    model.competition == Nothing && not (isReadOnlyBoard model)


applyLoadInput : String -> Model -> ( Model, Cmd Msg )
applyLoadInput raw model =
    if not (canLoadBuild model) then
        ( syncKeyPause { model | loadModal = Nothing }, Cmd.none )

    else
        case BuildLoad.decodeBuild Nothing raw of
            Ok decoded ->
                let
                    isFree =
                        decoded.mode == HashPayload.FreeBuilding

                    inventory =
                        if isFree then
                            []

                        else
                            decoded.inventory

                    doc =
                        if not isFree && List.isEmpty inventory then
                            List.foldl (\p acc -> Document.setGlued True p.id acc) decoded.document (Document.placements decoded.document)

                        else
                            decoded.document

                    ( resetStudio, resetCmd, _ ) =
                        Core.resetDocument doc model.studio

                    ( fittedStudio, fitCmd ) =
                        Core.fitView
                            (resetStudio
                                |> Core.setGlueEditable isFree
                                |> Core.setPasteEnabled (isFree || not (List.isEmpty inventory))
                                |> Core.clearSelection
                            )
                in
                ( syncKeyPause
                    (withTechnicSettings
                        { model
                            | studio = fittedStudio
                            , free = isFree
                            , inventory = inventory
                            , ringPart = Nothing
                            , loadModal = Nothing
                        }
                    )
                , Cmd.batch
                    [ Cmd.map StudioMsg resetCmd
                    , Cmd.map StudioMsg fitCmd
                    , Ports.closeQrScanner ()
                    ]
                )

            Err err ->
                let
                    message =
                        loadInputErrorMessage model.language err
                in
                ( syncKeyPause { model | loadModal = Just { pasteText = raw, pasteError = Just message } }
                , Cmd.none
                )


loadInputErrorMessage : Language -> BuildLoad.InputError -> String
loadInputErrorMessage lang err =
    case ( lang, err ) of
        ( Fi, BuildLoad.EmptyInput ) ->
            "Liitä rakennuslinkki tai LDraw-teksti ensin."

        ( En, BuildLoad.EmptyInput ) ->
            "Paste a build link or LDraw text first."

        ( Fi, BuildLoad.NoPlacementsInModel ) ->
            "Rakennelmassa ei ole yhtään osaa."

        ( En, BuildLoad.NoPlacementsInModel ) ->
            "That build has no parts."

        ( Fi, BuildLoad.InvalidInput ) ->
            "Linkkiä tai LDraw-tekstiä ei voitu lukea."

        ( En, BuildLoad.InvalidInput ) ->
            "Could not read that build link or LDraw text."


qrRejectionMessage : Language -> QrShare.ScanRejection -> String
qrRejectionMessage lang reason =
    case ( lang, reason ) of
        ( Fi, QrShare.RoomLink ) ->
            "Tuo QR-koodi on huonekutsu, ei rakennuslinkki."

        ( En, QrShare.RoomLink ) ->
            "That QR code is a room invite, not a build link."

        ( Fi, QrShare.PlayLink ) ->
            "Tuo QR-koodi on katselu- tai kisalinkki, ei rakennuslinkki."

        ( En, QrShare.PlayLink ) ->
            "That QR code is a viewer or competition link, not a build link."

        ( Fi, _ ) ->
            "Tuossa QR-koodissa ei ole kelvollista rakennuslinkkiä."

        ( En, _ ) ->
            "That QR code does not contain a valid build link."


{-| Run a studio edit and forward its effects.
-}
runCore : (Core.Model -> ( Core.Model, Cmd Core.Msg, List Core.Event )) -> Model -> ( Model, Cmd Msg )
runCore edit model =
    if model.viewerRoom /= Nothing || competitionLocked model || competitionWatching model then
        ( model, Cmd.none )

    else
        let
            ( nextStudio, studioCmd, events ) =
                edit model.studio

            nextModel =
                { model | studio = nextStudio }
        in
        ( nextModel
        , Cmd.batch [ Cmd.map StudioMsg studioCmd, handleCoreEvents events ]
        )


{-| Act on one studio event: a key the studio did not take becomes a shortcut,
and a double-click opens the context ring on the part under it.
-}
applyEvent : Core.Event -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
applyEvent event ( model, cmd ) =
    case event of
        Core.KeyAccepted keyEvent ->
            applyShortcut keyEvent ( model, cmd )

        Core.DoubleClickedAt x y ->
            let
                ( next, openCmd ) =
                    openRingAt x y model
            in
            ( next, Cmd.batch [ cmd, openCmd ] )

        _ ->
            ( model, cmd )


{-| Run the shortcut a key press stands for, after the studio has had its turn.
-}
applyShortcut : ViewportShortcuts.KeyEvent -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
applyShortcut keyEvent ( model, cmd ) =
    if model.menuOpen && closesMenu keyEvent then
        let
            ( next, actionCmd ) =
                update CloseMenu model
        in
        ( next, Cmd.batch [ cmd, actionCmd ] )

    else
        case PlayShortcuts.actionFor { glueEditable = model.free, helpVisible = model.helpOpen, menuOpen = model.menuOpen } keyEvent of
            Just PlayShortcuts.ToggleGlue ->
                let
                    ( next, actionCmd ) =
                        update ToggleGlue model
                in
                ( next, Cmd.batch [ cmd, actionCmd ] )

            Just PlayShortcuts.SelectNext ->
                let
                    ( next, actionCmd ) =
                        update (SelectNeighbour False) model
                in
                ( next, Cmd.batch [ cmd, actionCmd ] )

            Just PlayShortcuts.SelectPrevious ->
                let
                    ( next, actionCmd ) =
                        update (SelectNeighbour True) model
                in
                ( next, Cmd.batch [ cmd, actionCmd ] )

            Just PlayShortcuts.ToggleMotorDirection ->
                let
                    ( next, actionCmd ) =
                        update ToggleMotorDirection model
                in
                ( next, Cmd.batch [ cmd, actionCmd ] )

            Just PlayShortcuts.ToggleFloor ->
                let
                    ( next, actionCmd ) =
                        update ToggleFloor model
                in
                ( next, Cmd.batch [ cmd, actionCmd ] )

            Nothing ->
                case ViewportShortcuts.actionFor (shortcutContext model) keyEvent of
                    Just action ->
                        let
                            ( next, actionCmd ) =
                                update (msgForAction action) model
                        in
                        ( next, Cmd.batch [ cmd, actionCmd ] )

                    Nothing ->
                        ( model, cmd )


{-| Escape closes an open menu first. Asked of the studio's own shortcut table,
so the key is still matched in one place.
-}
closesMenu : ViewportShortcuts.KeyEvent -> Bool
closesMenu keyEvent =
    StudioShortcuts.actionFor
        { hasSelection = False
        , helpVisible = True
        , walking = False
        , inSubmodel = False
        , menuOpen = True
        }
        keyEvent
        == Just StudioShortcuts.CloseMenu


{-| What `Escape` and `?` need to know to pick between their meanings.
-}
shortcutContext : Model -> { helpVisible : Bool, walking : Bool }
shortcutContext model =
    { helpVisible = model.helpOpen
    , walking = model.studio.viewport.camera.navigation == Camera.Walk
    }


{-| Map a viewport shortcut to the message it stands for. Space is
`TogglePlay`, which does nothing outside Technic mode.
-}
msgForAction : ViewportShortcuts.Action -> Msg
msgForAction action =
    case action of
        ViewportShortcuts.TogglePlayback ->
            TogglePlay

        ViewportShortcuts.FitView ->
            FitView

        ViewportShortcuts.ToggleWalk ->
            viewportMsg Viewport.ToggleWalkMode

        ViewportShortcuts.LeaveWalk ->
            viewportMsg Viewport.ToggleWalkMode

        ViewportShortcuts.ToggleHelp ->
            ToggleHelp

        ViewportShortcuts.CloseHelp ->
            ToggleHelp

        ViewportShortcuts.ZoomIn ->
            viewportMsg (Viewport.Wheel -keyboardZoomStep)

        ViewportShortcuts.ZoomOut ->
            viewportMsg (Viewport.Wheel keyboardZoomStep)

        ViewportShortcuts.PresetFront ->
            viewportMsg (Viewport.SetViewPreset FrontView)

        ViewportShortcuts.PresetBack ->
            viewportMsg (Viewport.SetViewPreset BackView)

        ViewportShortcuts.PresetLeft ->
            viewportMsg (Viewport.SetViewPreset LeftView)

        ViewportShortcuts.PresetRight ->
            viewportMsg (Viewport.SetViewPreset RightView)

        ViewportShortcuts.PresetTop ->
            viewportMsg (Viewport.SetViewPreset TopView)

        ViewportShortcuts.PresetBottom ->
            viewportMsg (Viewport.SetViewPreset BottomView)

        ViewportShortcuts.PresetIsometric ->
            viewportMsg (Viewport.SetViewPreset IsometricView)


viewportMsg : Viewport.Msg -> Msg
viewportMsg =
    StudioMsg << Core.ViewportMsg


{-| How far `+` and `-` zoom, in wheel units.
-}
keyboardZoomStep : Float
keyboardZoomStep =
    200.0


handleCoreEvents : List Core.Event -> Cmd Msg
handleCoreEvents events =
    let
        toCmd ev =
            case ev of
                Core.FlattenRequested payload ->
                    Ports.requestGeometryFlatten payload

                Core.TappedAt x y ->
                    Task.perform (\now -> TapTimed x y (Time.posixToMillis now)) Time.now

                _ ->
                    Cmd.none
    in
    Cmd.batch (List.map toCmd events)


{-| Global subscriptions for Brick Play. The machine's clock runs only while it
plays.
-}
subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.batch
        [ Sub.map StudioMsg (Core.subscriptions model.studio)
        , Ports.geometryFlattened (StudioMsg << Core.geometryFlattened)
        , Ports.geometryFlattenFailed (StudioMsg << Core.geometryFlattenFailed)
        , Browser.Events.onResize WindowResized
        , Ports.thumbnailLoaded ThumbnailLoaded
        , Ports.snapshotReady SnapshotReady
        , Ports.snapshotProgress SnapshotProgress
        , Ports.snapshotFailed SnapshotFailed
        , Ports.testCommand TestCommand
        , Ports.broadcastStarted BroadcastStarted
        , Ports.broadcastStopped (\_ -> BroadcastStopped)
        , Ports.broadcastViewersChanged BroadcastViewersChanged
        , Ports.broadcastError BroadcastError
        , Ports.liveSnapshotReceived LiveSnapshotReceived
        , Ports.liveAnimationReceived LiveAnimationReceived
        , Ports.liveStatusChanged LiveStatusChanged
        , Ports.liveError LiveError
        , Ports.reverseStatusChanged ReverseStatusChanged
        , Ports.reverseParticipantUpdated ReverseParticipantUpdated
        , Ports.reverseParticipantLeft ReverseParticipantLeft
        , Ports.gamepadState GamepadUpdated
        , if canLoadBuild model then
            Sub.batch
                [ Ports.clipboardRead LoadClipboardReceived
                , Ports.clipboardReadFailed LoadClipboardFailed
                , Ports.qrCodeScanned LoadQrScanned
                , Ports.qrScannerError LoadQrFailed
                , Ports.fileContentReceived LoadFileReceived
                , Ports.fileLoadError LoadFileError
                , if model.loadModal /= Nothing then
                    Browser.Events.onKeyDown (Modal.modalKeyDecoder CloseLoadModal)

                  else
                    Sub.none
                ]

          else
            Sub.none
        , Ports.competitionEvent CompetitionEvent
        , case model.competition of
            Just c ->
                Sub.batch
                    [ -- The spotlight switches on the server clock: tick finer while it
                      -- shows, so projectors side by side switch together (≤ 250 ms
                      -- apart instead of up to a second).
                      Time.every
                        (if spotlightSeat model c /= Nothing then
                            250

                         else
                            1000
                        )
                        CompetitionTick
                    , if not model.reducedMotion && spotlightSeat model c /= Nothing then
                        Browser.Events.onAnimationFrameDelta SpotlightSpin

                      else
                        Sub.none
                    , if c.presentation then
                        Browser.Events.onKeyDown
                            (Decode.field "key" Decode.string
                                |> Decode.andThen
                                    (\key ->
                                        if key == "Escape" then
                                            Decode.succeed ExitPresentation

                                        else
                                            Decode.fail "not Escape"
                                    )
                            )

                      else
                        Sub.none
                    ]

            Nothing ->
                Sub.none
        , case model.reverseHostRoom of
            Just _ ->
                Time.every 1000 ReverseHostTick

            Nothing ->
                Sub.none
        , if model.playing || Gamepad.isConnected model.gamepad then
            Browser.Events.onAnimationFrameDelta Tick

          else
            Sub.none
        ]


{-| Render the Brick Play interface.
-}
view : Model -> Html Msg
view model =
    case model.competition of
        Just c ->
            if c.role == Competition.Participant then
                viewNormalBuilder model

            else
                case c.inspected |> Maybe.andThen (\seat -> Dict.get seat c.seats) of
                    Just seat ->
                        viewInspector model
                            { name = Competition.gridLabel model.language c seat
                            , bricks = seat.bricks
                            , online = seat.online
                            , onBack = InspectSeat Nothing
                            }

                    Nothing ->
                        viewCompetitionGrid model c

        Nothing ->
            viewWithoutCompetition model


viewWithoutCompetition : Model -> Html Msg
viewWithoutCompetition model =
    case model.viewerRoom of
        Just roomId ->
            viewChromelessViewer model roomId

        Nothing ->
            case model.reverseHostRoom of
                Just roomId ->
                    case model.inspectedParticipant of
                        Just participantId ->
                            viewInspectedParticipant model participantId

                        Nothing ->
                            viewReverseGrid model roomId

                Nothing ->
                    viewNormalBuilder model


viewNormalBuilder : Model -> Html Msg
viewNormalBuilder model =
    let
        -- While the camera overlay frames the shot, only the 3D view and the
        -- overlay show. Hidden parts become empty nodes in place, so the canvas
        -- keeps its position among the children and is not re-created.
        camera =
            cameraModal model /= Nothing

        hideForCamera node =
            if camera then
                text ""

            else
                node

        accomplished =
            technicMode model && Machine.isAccomplished model.machine

        gearCount =
            List.length model.machine.gears
    in
    div
        [ Attr.style "position" "fixed"
        , Attr.style "inset" "0"
        , Attr.style "overflow" "hidden"
        , Attr.style "background" "var(--color-brand)"
        , Attr.style "font-family" "var(--font-sans)"
        ]
        [ -- Top-left toolbar and status bar: the menu, help and play buttons sit at
          -- the top left, and temporary info pills (Bit drag, Tidy up, gear mesh
          -- status, first-select hint, touch part name, and accomplishment banner)
          -- grow horizontally beside them, keeping the vertical space above the
          -- brick palette free.
          hideForCamera <|
            header
                [ Attr.style "position" "absolute"
                , Attr.style "top" "0"
                , Attr.style "left" "0"
                , Attr.style "right" "0"
                , Attr.style "padding" BuilderLayout.safeTopBarPadding
                , Attr.style "display" "flex"
                , Attr.style "flex-wrap" "wrap"
                , Attr.style "align-items" "center"
                , Attr.style "gap" "0.5rem"
                , Attr.style "z-index" "20"
                , Attr.style "pointer-events" "none"
                , keepFocusOnCanvas
                ]
                [ h1 [ Attr.class "sr-only" ] [ text (I18n.appPlaygroundTitle model.language) ]
                , HamburgerMenu.viewWithLanguage model.language (menuConfig model)
                , shareButton model.language
                , helpButton (Gamepad.isConnected model.gamepad) model.language
                , if model.liveBroadcasting then
                    livePill model

                  else
                    text ""
                , case model.reverseParticipantRoom of
                    Just roomId ->
                        reverseParticipantBadge model roomId

                    Nothing ->
                        text ""
                , competitionTimerPill model
                , if technicMode model then
                    technicControls model

                  else
                    text ""
                , bitDragRow model
                , tidyRow model
                , if technicMode model then
                    gearRow model

                  else
                    text ""
                , hintRow model
                , touchLabel model
                , if accomplished then
                    accomplishmentBannerIn model.language gearCount

                  else
                    text ""
                ]

        -- 3D WebGL Canvas
        , Html.map StudioMsg (viewCanvas model)

        -- A competition's notice over the (locked) board
        , hideForCamera (competitionOverlay model)

        -- The context ring beside the selected part, over the canvas
        , hideForCamera (ringView model)

        -- Camera control: on a wide window the camera globe sits bottom-right,
        -- beside the dock. On a narrow window it shares the bottom row instead.
        , if isNarrow model || camera then
            text ""

          else
            div
                [ Attr.style "position" "absolute"
                , Attr.style "right" "0.75rem"
                , Attr.style "bottom" "0.75rem"
                , Attr.style "z-index" "10"
                ]
                [ globeControl model ]
        , if model.helpOpen then
            -- Above the header and bottom area (z-index 10 and 20), which would
            -- otherwise cover the top and bottom of the dialog.
            div
                [ Attr.style "position" "absolute"
                , Attr.style "top" "0"
                , Attr.style "left" "0"
                , Attr.style "right" "0"
                , Attr.style "bottom" "0"
                , Attr.style "z-index" "30"
                , Attr.style "pointer-events" "none"
                ]
                [ div
                    [ Attr.attribute "data-testid" "help-backdrop"
                    , Attr.attribute "aria-hidden" "true"
                    , onClick ToggleHelp
                    , Attr.style "position" "absolute"
                    , Attr.style "inset" "0"
                    , Attr.style "background" "color-mix(in srgb, var(--color-brand) 18%, transparent)"
                    , Attr.style "pointer-events" "auto"
                    ]
                    []
                , if model.coarsePointer || isNarrow model then
                    ShortcutHelp.viewTouchWithSections model.language
                        { rows = helpRows model, onClose = ToggleHelp }
                        (privacyHelpSections model.language)

                  else
                    ShortcutHelp.viewWithSections model.language
                        { rows = helpRows model, onClose = ToggleHelp }
                        (privacyHelpSections model.language)
                ]

          else
            text ""

        -- Bottom: the brick palette / kit dock (or narrow row with camera toggle)
        , hideForCamera (bottomArea model)
        , case model.toast of
            Just t ->
                viewToast t.message

            Nothing ->
                text ""
        , case cameraModal model of
            Just modal ->
                SnapshotModal.viewCameraOverlay model.language
                    { onSave = SnapshotSave
                    , onClose = SnapshotClose
                    , onStartRender = SnapshotRender
                    , onReframe = SnapshotReframe
                    , onSetAspect = SnapshotSetAspect
                    , onInteraction = SnapshotInteraction
                    }
                    (cameraViewSize model)
                    modal

            Nothing ->
                text ""
        , case model.shareModal of
            Just sm ->
                ShareModal.viewWithLanguage model.language
                    { language = model.language
                    , baseUrl = model.baseUrl
                    , free = model.free
                    , document = model.studio.document
                    , inventory = model.inventory
                    , liveBroadcasting = model.liveBroadcasting
                    , liveWatchUrl = model.liveWatchUrl
                    , liveViewerCount = model.liveViewerCount
                    , onToggleBroadcast = ToggleBroadcast
                    , onClose = CloseShareModal
                    , onSelectKind = SelectShareKind
                    , onCopyUrl = CopyShareUrl
                    , onToggleReverseSharing = ToggleReverseSharing
                    , onCopyParticipantUrl = CopyParticipantUrl
                    , onCopyHostUrl = CopyHostUrl
                    , onToggleQr = ToggleShareQr
                    , toMsg = ShareModalMsg
                    , onCreateCompetition = CreateCompetition
                    , onCopyText = CopyText
                    }
                    sm

            Nothing ->
                text ""
        , if canLoadBuild model then
            case model.loadModal of
                Just lm ->
                    Modal.loadBuildDialog
                        { id = "play-load-build-dialog"
                        , title =
                            if model.language == Fi then
                                "Lataa rakennelma"

                            else
                                "Load build"
                        , closeLabel =
                            if model.language == Fi then
                                "Sulje"

                            else
                                "Close"
                        , onClose = CloseLoadModal
                        , controls =
                            { layout = Modal.StackedPanel
                            , pasteText = lm.pasteText
                            , pasteError = lm.pasteError
                            , placeholder =
                                if model.language == Fi then
                                    "#b/...-linkki tai LDraw-teksti"

                                else
                                    "#b/... link or LDraw text"
                            , inputLabel =
                                if model.language == Fi then
                                    "Rakennelman linkki tai LDraw-teksti"

                                else
                                    "Build link or LDraw text"
                            , submitLabel =
                                if model.language == Fi then
                                    "Lataa"

                                else
                                    "Load"
                            , pasteClipboardLabel =
                                if model.language == Fi then
                                    "Liitä leikepöydältä"

                                else
                                    "Paste from clipboard"
                            , scanQrLabel =
                                if model.language == Fi then
                                    "Skannaa QR-koodi"

                                else
                                    "Scan QR code"
                            , uploadFile =
                                Just
                                    { label =
                                        if model.language == Fi then
                                            "Avaa tiedosto (.ldr / .mpd / .io)"

                                        else
                                            "Open file (.ldr / .mpd / .io)"
                                    , onUpload = RequestLoadFile
                                    }
                            , copyLink = Nothing
                            , hint =
                                Just
                                    (if model.language == Fi then
                                        "Liitä #b/...-linkki, #model=...-linkki tai LDraw-teksti, skannaa QR-koodi tai avaa tiedosto."

                                     else
                                        "Paste a #b/... link, #model=... link, or LDraw text, scan a QR code, or open a file."
                                    )
                            , onPasteTextChanged = LoadPasteChanged
                            , onSubmitPaste = SubmitLoadPaste
                            , onPasteFromClipboard = RequestLoadClipboard
                            , onOpenQrScanner = OpenLoadQrScanner
                            }
                        }

                Nothing ->
                    text ""

          else
            text ""
        , if model.tidyOpen then
            tidyPanel model

          else
            text ""
        , competitionNamePrompt model
        ]


viewChromelessViewer : Model -> String -> Html Msg
viewChromelessViewer model roomId =
    div
        [ Attr.style "position" "fixed"
        , Attr.style "inset" "0"
        , Attr.style "overflow" "hidden"
        , Attr.style "background" "var(--color-brand)"
        , Attr.style "font-family" "var(--font-sans)"
        ]
        [ -- 3D WebGL Canvas
          Html.map StudioMsg (viewCanvas model)

        -- Top-left Live status badge
        , div
            [ Attr.attribute "data-testid" "viewer-live-badge"
            , Attr.style "position" "absolute"
            , Attr.style "top" "1rem"
            , Attr.style "left" "1rem"
            , Attr.style "z-index" "20"
            , Attr.style "display" "flex"
            , Attr.style "align-items" "center"
            , Attr.style "gap" "0.5rem"
            , Attr.style "padding" "6px 14px"
            , Attr.style "border-radius" "9999px"
            , Attr.style "background" "rgba(0, 0, 0, 0.75)"
            , Attr.style "backdrop-filter" "blur(8px)"
            , Attr.style "-webkit-backdrop-filter" "blur(8px)"
            , Attr.style "color" "#ffffff"
            , Attr.style "font-size" "13px"
            , Attr.style "font-weight" "600"
            , Attr.style "pointer-events" "none"
            , Attr.style "box-shadow" "0 4px 12px rgba(0, 0, 0, 0.3)"
            ]
            [ div
                [ Attr.style "width" "8px"
                , Attr.style "height" "8px"
                , Attr.style "border-radius" "50%"
                , Attr.style "background"
                    (if model.viewerStatus == "live" then
                        "#ef4444"

                     else
                        "#eab308"
                    )
                ]
                []
            , text
                (if model.viewerStatus == "live" then
                    "LIVE · " ++ roomId

                 else if model.viewerStatus == "ended" then
                    case model.language of
                        Fi ->
                            "Lähetys päättyi"

                        En ->
                            "Broadcast ended"

                 else
                    case model.language of
                        Fi ->
                            "Yhdistetään…"

                        En ->
                            "Connecting…"
                )
            ]

        -- Camera Globe control for 3D inspection
        , div
            [ Attr.style "position" "absolute"
            , Attr.style "right" "0.75rem"
            , Attr.style "bottom" "0.75rem"
            , Attr.style "z-index" "10"
            ]
            [ globeControl model ]

        -- Toast messages (if any)
        , case model.toast of
            Just t ->
                viewToast t.message

            Nothing ->
                text ""
        ]


viewReverseGrid : Model -> String -> Html Msg
viewReverseGrid model roomId =
    let
        totalCount =
            Dict.size model.participants

        badgeText =
            case model.language of
                Fi ->
                    "PALIKKALEIKKI · " ++ roomId

                En ->
                    "GRID STUDIO · " ++ roomId

        activeCountText =
            case model.language of
                Fi ->
                    String.fromInt totalCount
                        ++ (if totalCount == 1 then
                                " osallistuja"

                            else
                                " osallistujaa"
                           )

                En ->
                    String.fromInt totalCount
                        ++ (if totalCount == 1 then
                                " participant"

                            else
                                " participants"
                           )
    in
    div
        [ Attr.style "position" "fixed"
        , Attr.style "inset" "0"
        , Attr.style "overflow-y" "auto"
        , Attr.style "background" "var(--color-bg-dark)"
        , Attr.style "color" "var(--color-text-on-dark)"
        , Attr.style "font-family" "var(--font-sans)"
        , Attr.class "flex flex-col min-h-screen"
        ]
        [ -- Sticky top header
          header
            [ Attr.class "sticky top-0 z-20 flex flex-wrap items-center justify-between gap-4 border-b px-4 py-2.5 shadow-xs"
            , Attr.style "background" "color-mix(in srgb, var(--color-bg-dark) 95%, transparent)"
            , Attr.style "border-color" "rgba(255, 255, 255, 0.1)"
            , Attr.style "backdrop-filter" "blur(8px)"
            , Attr.style "-webkit-backdrop-filter" "blur(8px)"
            ]
            [ div [ Attr.class "flex items-center gap-3" ]
                [ span
                    [ Attr.class "inline-flex items-center px-3 py-1 rounded-sm text-xs font-bold tracking-wider uppercase border"
                    , Attr.style "background" "rgba(255, 255, 255, 0.08)"
                    , Attr.style "border-color" "rgba(255, 255, 255, 0.15)"
                    , Attr.style "color" "var(--color-text-on-dark)"
                    ]
                    [ text badgeText ]
                , span
                    [ Attr.class "text-sm font-medium"
                    , Attr.style "color" "rgba(255, 255, 255, 0.65)"
                    ]
                    [ text activeCountText ]
                ]
            ]
        , -- Main body
          div [ Attr.class "flex-1 flex flex-col p-1 sm:p-1.5" ]
            [ if Dict.isEmpty model.participants then
                viewGridWaitingState model

              else
                viewGridParticipants model
            ]
        , -- Toast notifications
          case model.toast of
            Just t ->
                viewToast t.message

            Nothing ->
                text ""
        ]


viewGridWaitingState : Model -> Html Msg
viewGridWaitingState model =
    let
        title =
            case model.language of
                Fi ->
                    "Odotetaan osallistujia…"

                En ->
                    "Waiting for participants to open the link…"

        subtitle =
            case model.language of
                Fi ->
                    "Jaa osallistujan linkki jaettavasta näkymästä. Heidän rakennelmansa ilmestyvät tähän ruudukkoon reaaliajassa."

                En ->
                    "Share the participant link from the share dialog. Their builds will appear in this grid in real time."
    in
    div
        [ Attr.attribute "data-testid" "grid-waiting-state"
        , Attr.class "max-w-md mx-auto my-auto w-full p-8 text-center shadow-lg flex flex-col items-center gap-3"
        , Attr.style "background" "rgba(255, 255, 255, 0.04)"
        , Attr.style "border" "1px solid rgba(255, 255, 255, 0.1)"
        , Attr.style "color" "var(--color-text-on-dark)"
        ]
        [ div
            [ Attr.class "w-16 h-16 flex items-center justify-center mb-1"
            , Attr.style "background" "rgba(255, 255, 255, 0.08)"
            , Attr.style "color" "rgba(255, 255, 255, 0.7)"
            ]
            [ FeatherIcons.users
                |> FeatherIcons.withSize 32
                |> FeatherIcons.toHtml [ Attr.attribute "aria-hidden" "true" ]
            ]
        , h2
            [ Attr.class "text-xl font-bold"
            , Attr.style "color" "var(--color-text-on-dark)"
            ]
            [ text title ]
        , p
            [ Attr.class "text-sm max-w-sm"
            , Attr.style "color" "rgba(255, 255, 255, 0.65)"
            ]
            [ text subtitle ]
        ]


viewGridParticipants : Model -> Html Msg
viewGridParticipants model =
    let
        sortedParticipants =
            Dict.values model.participants
                |> List.sortBy .name
    in
    div
        [ Attr.class "grid grid-cols-1 sm:grid-cols-2 md:grid-cols-3 lg:grid-cols-4 xl:grid-cols-5 gap-1 sm:gap-1.5" ]
        (List.map (viewParticipantCard model) sortedParticipants)


{-| Returns true if a disconnected participant has been disconnected for at least 30 seconds.
-}
isParticipantDimmed : Int -> Participant -> Bool
isParticipantDimmed nowMillis p =
    if p.status == "disconnected" then
        case p.disconnectedAt of
            Just discAt ->
                nowMillis - discAt >= 30000

            Nothing ->
                False

    else
        False


viewParticipantCard : Model -> Participant -> Html Msg
viewParticipantCard model p =
    let
        isConnected =
            p.status == "connected"

        isDimmed =
            isParticipantDimmed model.nowMillis p
    in
    viewBuildCard model
        { attributes =
            [ Attr.attribute "data-testid" "participant-card"
            , Attr.attribute "data-participant-id" p.id
            , Attr.attribute "data-status" p.status
            , Attr.attribute "data-dimmed"
                (if isDimmed then
                    "true"

                 else
                    "false"
                )
            ]
        , dimmed = isDimmed
        , name = p.name
        , bricks = p.brickCount
        , thumbnail = p.thumbnail
        , online = isConnected
        , onInspect = InspectParticipant (Just p.id)
        , remove =
            Just
                { label =
                    case model.language of
                        Fi ->
                            "Poista osallistuja"

                        En ->
                            "Remove participant"
                , testId = "remove-participant-btn"
                , msg = RemoveParticipant p.id
                }
        , labelPx = Nothing
        }


{-| A participant's card on a grid: the thumbnail, the name with a status dot and
the brick count, an inspect button, and an optional remove button. Shared by
the Rinnakkaisleikki grid and the competition grid.
-}
viewBuildCard :
    Model
    ->
        { attributes : List (Html.Attribute Msg)
        , dimmed : Bool
        , name : String
        , bricks : Int
        , thumbnail : String
        , online : Bool
        , onInspect : Msg
        , remove : Maybe { label : String, testId : String, msg : Msg }
        , labelPx : Maybe Int
        }
    -> Html Msg
viewBuildCard model card =
    let
        brickCountLabel =
            bricksText model.language card.bricks

        inspectLabel =
            case model.language of
                Fi ->
                    "Tarkastele 3D"

                En ->
                    "Inspect in 3D"

        statusLabel =
            case model.language of
                Fi ->
                    if card.online then
                        "Yhdistetty"

                    else
                        "Yhteys katkennut"

                En ->
                    if card.online then
                        "Connected"

                    else
                        "Disconnected"

        nameSize =
            case card.labelPx of
                Just px ->
                    String.fromInt (max 11 (px * 6 // 10)) ++ "px"

                Nothing ->
                    "12px"
    in
    div
        (card.attributes
            ++ [ Attr.class
                    ("relative flex flex-col overflow-hidden border transition duration-300 "
                        ++ (if card.dimmed then
                                "opacity-40"

                            else
                                "opacity-100"
                           )
                    )
               , Attr.style "background" "var(--color-bg-dark)"
               , Attr.style "border-color" "rgba(255, 255, 255, 0.12)"
               , Attr.style "opacity"
                    (if card.dimmed then
                        "0.4"

                     else
                        "1"
                    )
               ]
        )
        [ -- 2D Thumbnail or fallback
          div
            [ Attr.class "w-full aspect-[4/3] flex items-center justify-center relative overflow-hidden"
            , Attr.style "background" "rgba(0, 0, 0, 0.4)"
            ]
            [ if String.isEmpty card.thumbnail then
                div
                    [ Attr.class "flex flex-col items-center justify-center gap-1.5"
                    , Attr.style "color" "rgba(255, 255, 255, 0.35)"
                    ]
                    [ Icon.featherSized 28 "box"
                    , span [ Attr.class "text-xs" ]
                        [ text
                            (case model.language of
                                Fi ->
                                    "Ei esikatselua"

                                En ->
                                    "No preview"
                            )
                        ]
                    ]

              else
                Html.img
                    [ Attr.src card.thumbnail
                    , Attr.alt card.name
                    , Attr.class "w-full h-full object-contain"
                    ]
                    []
            , -- Dark gradient overlay at the bottom for legibility
              div
                [ Attr.class "pointer-events-none absolute inset-x-0 bottom-0 h-16"
                , Attr.style "background" "linear-gradient(to top, rgba(5, 19, 29, 0.95) 0%, rgba(5, 19, 29, 0.5) 60%, transparent 100%)"
                ]
                []
            , -- Bottom-left overlay: Participant name and connection status
              div
                [ Attr.class "absolute bottom-2 left-2 z-10 flex items-center gap-1.5 max-w-[calc(100%-44px)] truncate" ]
                [ span
                    [ Attr.class
                        (if card.online then
                            "bg-emerald-500 shadow-[0_0_8px_rgba(16,185,129,0.7)]"

                         else
                            "bg-amber-400"
                        )
                    , Attr.style "width" "8px"
                    , Attr.style "height" "8px"
                    , Attr.style "border-radius" "50%"
                    , Attr.style "display" "inline-block"
                    , Attr.style "flex-shrink" "0"
                    , Attr.title statusLabel
                    ]
                    []
                , div
                    [ Attr.class "flex items-baseline gap-1.5 truncate" ]
                    [ span
                        [ Attr.class "font-bold text-xs truncate"
                        , Attr.style "font-size" nameSize
                        , Attr.style "color" "var(--color-text-on-dark)"
                        , Attr.style "text-shadow" "0 1px 3px rgba(0, 0, 0, 0.8)"
                        ]
                        [ text card.name ]
                    , span
                        [ Attr.class "text-[11px] truncate opacity-75"
                        , Attr.style "color" "var(--color-text-on-dark)"
                        , Attr.style "text-shadow" "0 1px 2px rgba(0, 0, 0, 0.8)"
                        ]
                        [ text ("· " ++ brickCountLabel) ]
                    ]
                ]
            , -- Bottom-right overlay: Focus in / 3D inspect button
              button
                [ Attr.type_ "button"
                , Attr.attribute "data-testid" "inspect-participant-btn"
                , Attr.attribute "aria-label" inspectLabel
                , Attr.title inspectLabel
                , onClick card.onInspect
                , Attr.class "absolute bottom-2 right-2 z-10 w-7 h-7 transition cursor-pointer flex items-center justify-center border"
                , Attr.style "background" "rgba(5, 19, 29, 0.75)"
                , Attr.style "border-color" "rgba(255, 255, 255, 0.25)"
                , Attr.style "color" "var(--color-text-on-dark)"
                ]
                [ FeatherIcons.maximize2
                    |> FeatherIcons.withSize 14
                    |> FeatherIcons.toHtml [ Attr.attribute "aria-hidden" "true" ]
                ]
            , case card.remove of
                Just removal ->
                    -- Top-right overlay: Remove participant button
                    button
                        [ Attr.type_ "button"
                        , Attr.attribute "data-testid" removal.testId
                        , Attr.attribute "aria-label" removal.label
                        , Attr.title removal.label
                        , onClick removal.msg
                        , Attr.class "absolute top-2 right-2 z-10 w-7 h-7 transition cursor-pointer flex items-center justify-center border"
                        , Attr.style "background" "rgba(5, 19, 29, 0.75)"
                        , Attr.style "border-color" "rgba(255, 255, 255, 0.25)"
                        , Attr.style "color" "var(--color-text-on-dark)"
                        ]
                        [ FeatherIcons.x
                            |> FeatherIcons.withSize 14
                            |> FeatherIcons.toHtml [ Attr.attribute "aria-hidden" "true" ]
                        ]

                Nothing ->
                    text ""
            ]
        ]


bricksText : Language -> Int -> String
bricksText lang n =
    case lang of
        Fi ->
            String.fromInt n
                ++ (if n == 1 then
                        " palikka"

                    else
                        " palikkaa"
                   )

        En ->
            String.fromInt n
                ++ (if n == 1 then
                        " brick"

                    else
                        " bricks"
                   )


viewInspectedParticipant : Model -> String -> Html Msg
viewInspectedParticipant model participantId =
    let
        maybeP =
            Dict.get participantId model.participants
    in
    viewInspector model
        { name =
            Maybe.map .name maybeP
                |> Maybe.withDefault ("Rakentaja " ++ String.left 4 participantId)
        , bricks =
            Maybe.map .brickCount maybeP
                |> Maybe.withDefault 0
        , online =
            Maybe.map (\p -> p.status == "connected") maybeP
                |> Maybe.withDefault False
        , onBack = InspectParticipant Nothing
        }


{-| A read-only 3D view of one participant's build (Rinnakkaisleikki or a
competition), with a back button and the name, brick count and connection.
-}
viewInspector : Model -> { name : String, bricks : Int, online : Bool, onBack : Msg } -> Html Msg
viewInspector model inspected =
    let
        participantName =
            inspected.name

        brickCount =
            inspected.bricks

        isConnected =
            inspected.online

        backLabel =
            case model.language of
                Fi ->
                    "Takaisin ruudukkoon"

                En ->
                    "Back to grid"

        brickCountText =
            case model.language of
                Fi ->
                    String.fromInt brickCount
                        ++ (if brickCount == 1 then
                                " palikka"

                            else
                                " palikkaa"
                           )

                En ->
                    String.fromInt brickCount
                        ++ (if brickCount == 1 then
                                " brick"

                            else
                                " bricks"
                           )

        statusText =
            case model.language of
                Fi ->
                    if isConnected then
                        "Yhdistetty"

                    else
                        "Yhteys katkennut"

                En ->
                    if isConnected then
                        "Connected"

                    else
                        "Disconnected"
    in
    div
        [ Attr.style "position" "fixed"
        , Attr.style "inset" "0"
        , Attr.style "overflow" "hidden"
        , Attr.style "background" "var(--color-brand)"
        , Attr.style "font-family" "var(--font-sans)"
        ]
        [ -- 3D WebGL Canvas
          Html.map StudioMsg (viewCanvas model)

        -- Top Bar
        , header
            [ Attr.style "position" "absolute"
            , Attr.style "top" "0.75rem"
            , Attr.style "left" "0.75rem"
            , Attr.style "right" "0.75rem"
            , Attr.style "display" "flex"
            , Attr.style "flex-wrap" "wrap"
            , Attr.style "align-items" "center"
            , Attr.style "gap" "0.5rem"
            , Attr.style "z-index" "20"
            , Attr.style "pointer-events" "none"
            ]
            [ -- Back to grid button
              button
                [ Attr.type_ "button"
                , Attr.attribute "data-testid" "close-inspector"
                , onClick inspected.onBack
                , Attr.class "inline-flex items-center gap-1.5 px-3 py-1.5 rounded-full text-xs font-semibold border shadow-md transition cursor-pointer"
                , Attr.style "background" "color-mix(in srgb, var(--color-bg-page) 92%, transparent)"
                , Attr.style "border-color" "var(--color-border-default)"
                , Attr.style "color" "var(--color-text-primary)"
                , Attr.style "backdrop-filter" "blur(8px)"
                , Attr.style "-webkit-backdrop-filter" "blur(8px)"
                , Attr.style "pointer-events" "auto"
                ]
                [ FeatherIcons.arrowLeft
                    |> FeatherIcons.withSize 14
                    |> FeatherIcons.toHtml [ Attr.attribute "aria-hidden" "true" ]
                , text backLabel
                ]

            -- Participant Info Pill
            , div
                [ Attr.attribute "data-testid" "inspector-participant-pill"
                , Attr.class "inline-flex items-center gap-2 px-3 py-1.5 rounded-full text-xs font-semibold border shadow-md"
                , Attr.style "background" "color-mix(in srgb, var(--color-bg-page) 92%, transparent)"
                , Attr.style "border-color" "var(--color-border-default)"
                , Attr.style "color" "var(--color-text-primary)"
                , Attr.style "backdrop-filter" "blur(8px)"
                , Attr.style "-webkit-backdrop-filter" "blur(8px)"
                , Attr.style "pointer-events" "auto"
                ]
                [ span [ Attr.class "font-bold text-sm" ] [ text participantName ]
                , span
                    [ Attr.class "text-xs"
                    , Attr.style "color" "var(--color-text-muted)"
                    ]
                    [ text ("(" ++ brickCountText ++ ")") ]
                , span
                    [ Attr.class
                        (if isConnected then
                            "bg-emerald-500"

                         else
                            "bg-amber-400"
                        )
                    , Attr.style "width" "8px"
                    , Attr.style "height" "8px"
                    , Attr.style "border-radius" "50%"
                    , Attr.style "display" "inline-block"
                    ]
                    []
                , span
                    [ Attr.class "text-xs"
                    , Attr.style "color" "var(--color-text-muted)"
                    ]
                    [ text statusText ]
                ]
            ]

        -- Camera Globe control for 3D orbiting/inspection
        , div
            [ Attr.style "position" "absolute"
            , Attr.style "right" "0.75rem"
            , Attr.style "bottom" "0.75rem"
            , Attr.style "z-index" "10"
            ]
            [ globeControl model ]

        -- Toast messages (if any)
        , case model.toast of
            Just t ->
                viewToast t.message

            Nothing ->
                text ""
        ]


livePill : Model -> Html Msg
livePill model =
    button
        [ Attr.type_ "button"
        , Attr.attribute "data-testid" "header-live-pill"
        , Attr.attribute "aria-label" "Live Crafting Broadcast"
        , Html.Events.onClick OpenShareModal
        , Attr.style "display" "inline-flex"
        , Attr.style "align-items" "center"
        , Attr.style "gap" "6px"
        , Attr.style "padding" "4px 10px"
        , Attr.style "border-radius" "9999px"
        , Attr.style "background" "rgba(239, 68, 68, 0.95)"
        , Attr.style "color" "#ffffff"
        , Attr.style "font-size" "12px"
        , Attr.style "font-weight" "700"
        , Attr.style "letter-spacing" "0.02em"
        , Attr.style "border" "none"
        , Attr.style "cursor" "pointer"
        , Attr.style "box-shadow" "0 2px 8px rgba(239, 68, 68, 0.4)"
        , Attr.style "pointer-events" "auto"
        ]
        [ div
            [ Attr.style "width" "6px"
            , Attr.style "height" "6px"
            , Attr.style "border-radius" "50%"
            , Attr.style "background" "#ffffff"
            ]
            []
        , text
            ("LIVE · "
                ++ String.fromInt model.liveViewerCount
                ++ (if model.language == Fi then
                        if model.liveViewerCount == 1 then
                            " katsoja"

                        else
                            " katsojaa"

                    else if model.liveViewerCount == 1 then
                        " viewer"

                    else
                        " viewers"
                   )
            )
        ]


reverseParticipantBadge : Model -> String -> Html Msg
reverseParticipantBadge model roomId =
    let
        isLive =
            model.reverseStatus == "live"

        statusText =
            case model.language of
                Fi ->
                    if isLive then
                        "Yhdistetty istuntoon · " ++ roomId

                    else
                        "Yhdistetään istuntoon… · " ++ roomId

                En ->
                    if isLive then
                        "Linked to session · " ++ roomId

                    else
                        "Connecting to session… · " ++ roomId

        placedCount =
            List.length (Core.getPlacements model.studio)

        unitText =
            case model.language of
                Fi ->
                    if placedCount == 1 then
                        "palikka"

                    else
                        "palikkaa"

                En ->
                    if placedCount == 1 then
                        "brick"

                    else
                        "bricks"

        nameText =
            participantDisplayName model.language model.participantName
                ++ " ("
                ++ String.fromInt placedCount
                ++ " "
                ++ unitText
                ++ ")"
    in
    div
        [ Attr.attribute "data-testid" "reverse-participant-badge"
        , Attr.style "display" "inline-flex"
        , Attr.style "align-items" "center"
        , Attr.style "gap" "6px"
        , Attr.style "padding" "4px 10px"
        , Attr.style "border-radius" "9999px"
        , Attr.style "background" "color-mix(in srgb, var(--color-brand) 85%, transparent)"
        , Attr.style "color" "var(--color-text-on-dark)"
        , Attr.style "font-size" "12px"
        , Attr.style "font-weight" "600"
        , Attr.style "letter-spacing" "0.02em"
        , Attr.style "border" "1px solid color-mix(in srgb, var(--color-text-on-dark) 20%, transparent)"
        , Attr.style "pointer-events" "auto"
        ]
        [ div
            [ Attr.class
                (if isLive then
                    "w-2 h-2 rounded-full bg-emerald-500 inline-block"

                 else
                    "w-2 h-2 rounded-full bg-amber-400 inline-block"
                )
            ]
            []
        , span [] [ text statusText ]
        , span [ Attr.style "opacity" "0.5" ] [ text "·" ]
        , span [] [ text nameText ]
        ]


{-| The Tidy up pill: shown only when the build has problems and no preview is
open. It sits in the top-left toolbar row.
-}
tidyRow : Model -> Html Msg
tidyRow model =
    if model.tidyOpen || List.isEmpty model.tidy then
        text ""

    else
        div
            [ Attr.style "display" "flex"
            , Attr.style "justify-content" "center"
            , Attr.style "max-width" "100%"
            , Attr.style "min-width" "0"
            , Attr.style "overflow" "hidden"
            , Attr.style "white-space" "nowrap"
            ]
            [ tidyPill model.language model.tidy ]


tidyPill : Language -> List Health.Fix -> Html Msg
tidyPill lang fixes =
    button
        [ onClick OpenTidy
        , Attr.attribute "data-tidy-pill" ""
        , Attr.title (I18n.tidyPreviewTip lang)
        , Attr.attribute "aria-haspopup" "dialog"
        , Attr.style "pointer-events" "auto"
        , Attr.style "align-self" "center"
        , Attr.style "max-width" "100%"
        , Attr.style "padding" "0.3125rem 0.875rem"
        , Attr.style "background" "rgba(5, 19, 29, 0.85)"
        , Attr.style "backdrop-filter" "blur(8px)"
        , Attr.style "border-radius" "9999px"
        , Attr.style "border" "1px solid var(--color-brand-yellow)"
        , Attr.style "color" "var(--color-brand-yellow)"
        , Attr.style "font-family" "var(--font-sans)"
        , Attr.style "font-size" "0.8125rem"
        , Attr.style "font-weight" "600"
        , Attr.style "white-space" "nowrap"
        , Attr.style "overflow" "hidden"
        , Attr.style "text-overflow" "ellipsis"
        , Attr.style "cursor" "pointer"
        ]
        [ text (tidyLabelIn lang fixes) ]


{-| The pill's words: "1 loose brick · Tidy up", "1 overlapping brick · Tidy up", "3 loose bricks · Tidy up".
-}
tidyLabel : List Health.Fix -> String
tidyLabel fixes =
    tidyLabelIn En fixes


tidyLabelIn : Language -> List Health.Fix -> String
tidyLabelIn lang fixes =
    let
        count =
            List.length fixes

        hasSnap =
            List.any (\f -> f.reason == Health.SnapToStud) fixes

        hasOverlap =
            List.any
                (\f ->
                    case f.reason of
                        Health.LiftOut _ ->
                            True

                        _ ->
                            False
                )
                fixes
    in
    I18n.tidyPillLabel lang { count = count, hasOverlap = hasOverlap, hasSnap = hasSnap }


{-| The Tidy up preview: an accessible dialog listing the moves, with Apply and
Cancel. The moved parts are outlined and their ghosts drawn in the studio.
-}
tidyPanel : Model -> Html Msg
tidyPanel model =
    let
        count =
            List.length model.tidy

        summary =
            I18n.tidySummary model.language count
    in
    div
        [ Attr.attribute "role" "dialog"
        , Attr.attribute "aria-modal" "true"
        , Attr.attribute "aria-labelledby" "tidy-title"
        , Attr.attribute "aria-describedby" "tidy-summary"
        , Attr.attribute "data-tidy-preview" ""
        , Attr.style "position" "absolute"
        , Attr.style "top" "4.5rem"
        , Attr.style "left" "1rem"
        , Attr.style "width" "min(22rem, calc(100% - 2rem))"
        , Attr.style "max-height" "calc(100% - 9rem)"
        , Attr.style "overflow-y" "auto"
        , Attr.style "padding" "1rem 1.125rem"
        , Attr.style "background" "rgba(5, 19, 29, 0.95)"
        , Attr.style "border" "1px solid rgba(255, 255, 255, 0.2)"
        , Attr.style "border-radius" "0.75rem"
        , Attr.style "box-shadow" "0 4px 16px rgba(0, 0, 0, 0.5)"
        , Attr.style "color" "var(--color-text-on-dark)"
        , Attr.style "font-family" "var(--font-sans)"
        , Attr.style "font-size" "0.875rem"
        , Attr.style "z-index" "25"
        , Attr.style "pointer-events" "auto"
        ]
        [ h2
            [ Attr.id "tidy-title"
            , Attr.style "margin" "0 0 0.375rem"
            , Attr.style "font-size" "1rem"
            , Attr.style "font-weight" "700"
            ]
            [ text (I18n.tidyTitle model.language) ]
        , p
            [ Attr.id "tidy-summary"
            , Attr.style "margin" "0 0 0.625rem"
            ]
            [ text summary ]
        , ul
            [ Attr.attribute "aria-label" (I18n.tidyPlannedMoves model.language)
            , Attr.style "margin" "0 0 0.875rem"
            , Attr.style "padding-left" "1.125rem"
            ]
            (List.map
                (\fix -> li [ Attr.style "margin" "0.125rem 0" ] [ text (Health.describeIn model.language (tidyPartTitle model) model.studio.document fix) ])
                model.tidy
            )
        , div
            [ Attr.style "display" "flex"
            , Attr.style "justify-content" "flex-end"
            , Attr.style "gap" "0.5rem"
            ]
            [ tidyButton False CancelTidy (I18n.tidyCancel model.language)
            , tidyButton True ApplyTidy (I18n.tidyApply model.language)
            ]
        ]


tidyButton : Bool -> Msg -> String -> Html Msg
tidyButton primary msg label =
    button
        [ onClick msg
        , Attr.style "padding" "0.375rem 0.875rem"
        , Attr.style "font-size" "0.875rem"
        , Attr.style "font-weight" "700"
        , Attr.style "border" "none"
        , Attr.style "border-radius" "0.375rem"
        , Attr.style "background"
            (if primary then
                "var(--color-brand-yellow)"

             else
                "rgba(255, 255, 255, 0.15)"
            )
        , Attr.style "color"
            (if primary then
                "var(--color-brand)"

             else
                "var(--color-text-on-dark)"
            )
        , Attr.style "cursor" "pointer"
        , Attr.class "touch-target"
        ]
        [ text label ]


{-| A part's readable name for Tidy up's sentences: its curated Free catalog
description ("2 x 4 brick") when it has one, else the .dat title the thumbnail
pipeline sent, lower-cased so it reads inside a sentence, else its part number.
-}
tidyPartTitle : Model -> String -> Int -> String
tidyPartTitle model file color =
    case
        List.concatMap FreeCatalog.entriesFor FreeCatalog.tabs
            |> List.filter (\entry -> String.toLower entry.file == String.toLower file)
            |> List.head
    of
        Just entry ->
            entry.description

        Nothing ->
            case Dict.get (PartCard.thumbnailKey file color) model.thumbnails of
                Just thumb ->
                    if String.isEmpty (String.trim thumb.title) then
                        case model.language of
                            Fi ->
                                "osa " ++ partNumber file

                            En ->
                                "part " ++ partNumber file

                    else
                        String.toLower thumb.title

                Nothing ->
                    case model.language of
                        Fi ->
                            "osa " ++ partNumber file

                        En ->
                            "part " ++ partNumber file


{-| Asks the thumbnail pipeline for the parts a Tidy up move names, so that the
move list can use their .dat titles. A part that already has a thumbnail is
skipped, and the pipeline's title arrives as `ThumbnailLoaded`.
-}
requestTidyTitles : Model -> Cmd Msg
requestTidyTitles model =
    let
        moved =
            List.filterMap
                (\fix ->
                    Document.getPlacement fix.placement model.studio.document
                        |> Maybe.map (\placed -> ( placed.part, placed.color ))
                )
                model.tidy
    in
    case thumbnailRequests moved model.thumbnails of
        [] ->
            Cmd.none

        requests ->
            Ports.requestThumbnails requests


{-| Toast notification overlay.
-}
viewToast : String -> Html Msg
viewToast message =
    div
        [ Attr.attribute "role" "status"
        , Attr.attribute "aria-live" "polite"
        , Attr.style "position" "fixed"
        , Attr.style "top" "1rem"
        , Attr.style "left" "50%"
        , Attr.style "transform" "translateX(-50%)"
        , Attr.style "background" "rgba(5, 19, 29, 0.95)"
        , Attr.style "color" "var(--color-text-on-dark)"
        , Attr.style "padding" "0.625rem 1.125rem"
        , Attr.style "border-radius" "0.5rem"
        , Attr.style "border" "1px solid rgba(255, 255, 255, 0.2)"
        , Attr.style "box-shadow" "0 4px 16px rgba(0, 0, 0, 0.5)"
        , Attr.style "font-size" "0.875rem"
        , Attr.style "font-weight" "500"
        , Attr.style "z-index" "60"
        , Attr.style "pointer-events" "none"
        , Attr.style "display" "flex"
        , Attr.style "align-items" "center"
        , Attr.style "gap" "0.5rem"
        ]
        [ Icon.featherSized 16 "check"
        , text message
        ]


{-| Below this window width (CSS px, a portrait phone) the bottom area shows
either the dock or the camera globe, never both.
-}
narrowWidth : Int
narrowWidth =
    600


isNarrow : Model -> Bool
isNarrow model =
    model.windowWidth < narrowWidth


{-| The bottom area: the dock on a wide window, or `narrowRow` (the dock, mobile
context toolbar or camera globe, plus the camera toggle) on a narrow window.
All temporary status pills sit in the top-left toolbar, keeping the space above
the dock free.
-}
bottomArea : Model -> Html Msg
bottomArea model =
    div
        ([ Attr.style "position" "absolute"
         , Attr.style "bottom" "0.75rem"
         , Attr.style "padding" BuilderLayout.safeDockPadding
         , Attr.style "box-sizing" "border-box"
         , Attr.style "display" "flex"
         , Attr.style "flex-direction" "column"
         , Attr.style "align-items" "center"
         , Attr.style "z-index" "10"
         , Attr.style "pointer-events" "none"
         ]
            ++ dockPlacement model.windowWidth
        )
        [ if isNarrow model then
            narrowRow model

          else
            viewDock model
        ]


{-| The Bit-drag toggle pill shown in the top-left toolbar whenever a movable
brick is selected or being dragged: it switches body drags to 1-LDU movement
without magnetic snapping. Shift+drag separately prefers the nearest snap.
-}
bitDragRow : Model -> Html Msg
bitDragRow model =
    if not (Core.selectionMovable model.studio || Core.isDragging model.studio) then
        text ""

    else
        let
            active =
                Core.isBitDrag model.studio
        in
        div
            [ Attr.style "display" "flex"
            , Attr.style "justify-content" "center"
            , Attr.style "max-width" "100%"
            ]
            [ button
                [ onClick ToggleBitDrag
                , preventDefaultOn "touchstart" (Decode.succeed ( ToggleBitDrag, True ))
                , keepFocusOnCanvas
                , Attr.attribute "data-bit-drag" ""
                , Attr.attribute "aria-label" (I18n.ringBitStepTip model.language)
                , Attr.attribute "aria-pressed"
                    (if active then
                        "true"

                     else
                        "false"
                    )
                , Attr.title (I18n.ringBitStepTip model.language)
                , Attr.class "touch-target"
                , Attr.style "pointer-events" "auto"
                , Attr.style "display" "inline-flex"
                , Attr.style "align-items" "center"
                , Attr.style "gap" "0.375rem"
                , Attr.style "height" "2.25rem"
                , Attr.style "padding" "0 0.75rem"
                , Attr.style "border-radius" "9999px"
                , Attr.style "border"
                    (if active then
                        "1px solid var(--color-brand-yellow)"

                     else
                        "1px solid rgba(255, 255, 255, 0.25)"
                    )
                , Attr.style "background"
                    (if active then
                        "var(--color-brand-yellow)"

                     else
                        "rgba(5, 19, 29, 0.75)"
                    )
                , Attr.style "color"
                    (if active then
                        "var(--color-brand)"

                     else
                        "var(--color-text-on-dark)"
                    )
                , Attr.style "backdrop-filter" "blur(8px)"
                , Attr.style "font-family" "var(--font-sans)"
                , Attr.style "font-size" "0.8125rem"
                , Attr.style "font-weight" "700"
                , Attr.style "cursor" "pointer"
                ]
                [ Icon.featherSized 16 "crosshair"
                , span [] [ text (I18n.ringBitStep model.language) ]
                ]
            ]


{-| The narrow bottom row: the dock (or the mobile context toolbar while a part's
ring is open, or the camera globe) and the toggle between them, at a finger-sized
width. In a fixed model (no dock), shows the mobile context toolbar or the camera
globe directly without the toggle.
-}
narrowRow : Model -> Html Msg
narrowRow model =
    if not model.free && List.isEmpty model.inventory then
        div
            [ Attr.style "display" "flex"
            , Attr.style "align-items" "flex-end"
            , Attr.style "justify-content" "flex-end"
            , Attr.style "width" "100%"
            , Attr.style "min-width" "0"
            , Attr.style "pointer-events" "auto"
            ]
            [ case model.ringPart of
                Just id ->
                    Ring.mobileView (ringConfig model id)

                Nothing ->
                    globeControl model
            ]

    else
        div
            [ Attr.style "display" "flex"
            , Attr.style "align-items" "flex-end"
            , Attr.style "gap" "0.5rem"
            , Attr.style "width" "100%"
            , Attr.style "min-width" "0"
            ]
            [ div
                [ Attr.style "display" "flex"
                , Attr.style "justify-content" "center"
                , Attr.style "flex" "1 1 auto"
                , Attr.style "min-width" "0"
                , Attr.style "overflow-x" "auto"
                , Attr.style "overflow-y" "hidden"
                , Attr.style "scrollbar-width" "none"
                , Attr.style "-ms-overflow-style" "none"
                , Attr.class "scroll-none"
                , Attr.style "pointer-events" "auto"
                ]
                [ if model.cameraShown then
                    globeControl model

                  else
                    case model.ringPart of
                        Just id ->
                            Ring.mobileView (ringConfig model id)

                        Nothing ->
                            viewDock model
                ]
            , cameraToggle model
            ]


{-| The toggle between the dock and the camera globe on a narrow window. Its icon
shows what is on screen now; `aria-pressed` is on while the camera is shown.
-}
cameraToggle : Model -> Html Msg
cameraToggle model =
    let
        icon =
            if model.cameraShown then
                FeatherIcons.camera

            else
                FeatherIcons.box
    in
    button
        [ onClick ToggleCameraPanel
        , Attr.attribute "aria-label" (I18n.cameraControls model.language)
        , Attr.attribute "aria-pressed"
            (if model.cameraShown then
                "true"

             else
                "false"
            )
        , Attr.title (I18n.cameraControls model.language)
        , Attr.class "touch-target"
        , Attr.style "display" "flex"
        , Attr.style "flex-shrink" "0"
        , Attr.style "align-items" "center"
        , Attr.style "justify-content" "center"
        , Attr.style "width" "2.75rem"
        , Attr.style "height" "2.75rem"
        , Attr.style "padding" "0"
        , Attr.style "border" "1px solid rgba(255, 255, 255, 0.15)"
        , Attr.style "border-radius" "0.75rem"
        , Attr.style "background" "rgba(5, 19, 29, 0.9)"
        , Attr.style "color" "var(--color-text-on-dark)"
        , Attr.style "cursor" "pointer"
        , Attr.style "pointer-events" "auto"
        , keepFocusOnCanvas
        ]
        [ icon
            |> FeatherIcons.withSize 20
            |> FeatherIcons.toHtml [ Attr.attribute "aria-hidden" "true" ]
        ]


{-| The shared camera globe, with the zoom slider, the reset button and the
realistic-rendering and snapshot buttons.
-}
globeControl : Model -> Html Msg
globeControl model =
    let
        floorButton =
            Button.icon
                { icon = Icon.feather "grid"
                , label = I18n.cameraFloor model.language
                , shortcut = Just "G"
                , pressed = Just model.floorEnabled
                , enabled = True
                , showLabel = False
                }
                ToggleFloor

        extras =
            if model.viewerRoom /= Nothing then
                [ Button.icon
                    { icon = Icon.feather "sun"
                    , label = I18n.cameraRealistic model.language
                    , shortcut = Nothing
                    , pressed = Just (Core.renderQuality model.studio == Style.Realistic)
                    , enabled = True
                    , showLabel = False
                    }
                    ToggleRealistic
                , floorButton
                ]

            else
                [ Button.icon
                    { icon = Icon.feather "sun"
                    , label = I18n.cameraRealistic model.language
                    , shortcut = Nothing
                    , pressed = Just (Core.renderQuality model.studio == Style.Realistic)
                    , enabled = True
                    , showLabel = False
                    }
                    ToggleRealistic
                , floorButton
                , Button.icon
                    { icon = Icon.feather "camera"
                    , label = I18n.cameraTakeSnapshot model.language
                    , shortcut = Nothing
                    , pressed = Nothing
                    , enabled = True
                    , showLabel = False
                    }
                    CaptureSnapshot
                ]
    in
    CameraGlobe.viewWithLight (Core.lightDirection model.studio)
        { camera = model.studio.viewport.camera
        , onPress = GlobePressed
        , onMove = GlobeMoved
        , onRelease = GlobeReleased
        , onZoom = ZoomTo
        , onZoomDone = ZoomDone
        , onReset = ResetView
        , extras =
            [ div
                [ keepFocusOnCanvas
                , Attr.style "display" "contents"
                ]
                extras
            ]
        }


{-| On touch screens, where tooltips never show: the name of the dock part last
tapped, in the top-left toolbar. Hidden while the camera globe or mobile context
menu takes the bottom row.
-}
touchLabel : Model -> Html Msg
touchLabel model =
    case model.lastTapped of
        Just name ->
            if isNarrow model && (model.cameraShown || model.ringPart /= Nothing) then
                text ""

            else
                div
                    [ Attr.class "touch-only"
                    , Attr.style "max-width" "100%"
                    , Attr.style "overflow" "hidden"
                    , Attr.style "text-overflow" "ellipsis"
                    , Attr.style "white-space" "nowrap"
                    , Attr.style "padding" "0.125rem 0.75rem"
                    , Attr.style "border-radius" "9999px"
                    , Attr.style "background" "rgba(5, 19, 29, 0.85)"
                    , Attr.style "color" "var(--color-text-on-dark)"
                    , Attr.style "font-size" "0.8125rem"
                    , Attr.style "font-weight" "600"
                    , Attr.style "pointer-events" "auto"
                    ]
                    [ Keyed.node "span" [] [ ( name, span [] [ text name ] ) ] ]

        Nothing ->
            text ""


{-| The width of both docks (the free dock and the kit). Fixed, so the cards in
the dock, or the search results, never widen it: a dock sized to its content
would grow under the camera globe. A narrower window clips it to its own width.
-}
dockWidth : String
dockWidth =
    "40rem"


{-| Below this window width (CSS px), centering the palette dock causes its
right edge to overlap the camera globe in the bottom-right corner. The dock
pins to the left instead, reserving clear space for the camera controls.
-}
dockOverlapWidth : Int
dockOverlapWidth =
    1100


{-| Where the bottom area sits. Centred when there is room, leaving the globe its
corner on the right; on a narrow window it spans the width.
-}
dockPlacement : Int -> List (Html.Attribute Msg)
dockPlacement windowWidth =
    if windowWidth < narrowWidth then
        [ Attr.style "left" "0.75rem"
        , Attr.style "right" "0.75rem"
        ]

    else if windowWidth < dockOverlapWidth then
        [ Attr.style "left" "0.75rem"
        , Attr.style "max-width" "calc(100vw - 16rem)"
        ]

    else
        [ Attr.style "left" "50%"
        , Attr.style "transform" "translateX(-50%)"
        , Attr.style "max-width" "calc(100vw - 24rem)"
        ]


{-| The gear mesh status pill, keyed by its text so a changed status replaces it,
and truncated rather than overflowing a narrow screen.
-}
gearRow : Model -> Html Msg
gearRow model =
    case GearFeedback.gearFeedback (Set.toList model.studio.selection) model.studio.document of
        Just feedback ->
            let
                label =
                    GearFeedback.feedbackTextIn model.language feedback
            in
            div
                [ Attr.style "display" "flex"
                , Attr.style "justify-content" "center"
                , Attr.style "max-width" "100%"
                , Attr.style "min-width" "0"
                , Attr.style "overflow" "hidden"
                , Attr.style "white-space" "nowrap"
                ]
                [ Keyed.node "span" [ Attr.style "display" "contents" ] [ ( label, GearFeedback.pillIn model.language feedback ) ] ]

        Nothing ->
            text ""


{-| The top-left menu: download .io, undo, redo, delete and clear. Each item
does what its keyboard shortcut does.
-}
menuConfig : Model -> HamburgerMenu.Config Msg
menuConfig model =
    { id = menuId
    , open = model.menuOpen
    , onToggle = ToggleMenu
    , onClose = CloseMenu
    , languageToggle =
        Just
            { current = model.language
            , onSelect = SetLanguage
            }
    , items =
        (if canLoadBuild model then
            [ { label =
                    if model.language == Fi then
                        "Lataa..."

                    else
                        "Load..."
              , shortcut = ""
              , enabled = True
              , onSelect = MenuPicked OpenLoadModal
              }
            ]

         else
            []
        )
            ++ [ { label = I18n.menuDownloadIo model.language, shortcut = "", enabled = not (List.isEmpty (Core.getPlacements model.studio)), onSelect = MenuPicked DownloadIo }
               , { label = I18n.menuUndo model.language, shortcut = "Ctrl+Z", enabled = Core.canUndo model.studio, onSelect = MenuPicked Undo }
               , { label = I18n.menuRedo model.language, shortcut = "Ctrl+Shift+Z", enabled = Core.canRedo model.studio, onSelect = MenuPicked Redo }
               , { label = I18n.menuDelete model.language, shortcut = "Del", enabled = Core.hasSelection model.studio, onSelect = MenuPicked Delete }
               , { label = I18n.menuClear model.language, shortcut = "", enabled = clearable model, onSelect = MenuPicked Clear }
               ]
    }


{-| The visible share button: it opens the share modal, situated between the
hamburger menu and the help button.
-}
shareButton : Language -> Html Msg
shareButton lang =
    button
        [ onClick OpenShareModal
        , Attr.attribute "aria-label" (I18n.menuShare lang)
        , Attr.title (I18n.menuShare lang)
        , Attr.style "display" "flex"
        , Attr.style "flex-shrink" "0"
        , Attr.style "align-items" "center"
        , Attr.style "justify-content" "center"
        , Attr.style "width" "2.25rem"
        , Attr.style "height" "2.25rem"
        , Attr.style "padding" "0"
        , Attr.style "border" "1px solid rgba(255, 255, 255, 0.15)"
        , Attr.style "border-radius" "0.5rem"
        , Attr.style "background" "rgba(5, 19, 29, 0.85)"
        , Attr.style "color" "var(--color-text-on-dark)"
        , Attr.style "cursor" "pointer"
        , Attr.style "pointer-events" "auto"
        , Attr.style "transition" "all 150ms ease"
        , Attr.class "touch-target"
        ]
        [ Icon.featherSized 18 "share-2" ]


{-| Whether Clear has anything to remove: any part in free building, else any
unglued part (a puzzle's glued parts stay).
-}
clearable : Model -> Bool
clearable model =
    if model.free then
        not (List.isEmpty (Core.getPlacements model.studio))

    else
        List.any (\p -> not (Core.isGlued p.id model.studio)) (Core.getPlacements model.studio)


{-| The visible shortcut-reference button: it toggles the help overlay, as the
`?` key does.
-}
helpButton : Bool -> Language -> Html Msg
helpButton xboxConnected lang =
    button
        [ onClick ToggleHelp
        , Attr.attribute "aria-label" (I18n.headerShortcuts lang)
        , Attr.title (I18n.headerShortcuts lang)
        , Attr.style "display" "flex"
        , Attr.style "flex-shrink" "0"
        , Attr.style "align-items" "center"
        , Attr.style "justify-content" "center"
        , Attr.style "width" "2.25rem"
        , Attr.style "height" "2.25rem"
        , Attr.style "padding" "0"
        , Attr.style "border" "1px solid rgba(255, 255, 255, 0.15)"
        , Attr.style "border-radius" "0.5rem"
        , Attr.style "background" "rgba(5, 19, 29, 0.85)"
        , Attr.style "color" "var(--color-text-on-dark)"
        , Attr.style "cursor" "pointer"
        , Attr.style "pointer-events" "auto"
        , Attr.style "transition" "all 150ms ease"
        , Attr.class "touch-target"
        ]
        [ XboxHints.smallHintOrIcon xboxConnected BtnStart (Icon.featherSized 18 "help-circle") ]


{-| The DOM id of the menu panel, for `aria-controls`.
-}
menuId : String
menuId =
    "play-menu"


{-| The accomplishment banner: a polite live status line, in the green of the
LDraw palette's Green (the theme has no green token). It is one line, the height
of the top buttons, and ellipsizes on a narrow window.
-}
accomplishmentBanner : Int -> Html Msg
accomplishmentBanner =
    accomplishmentBannerIn En


accomplishmentBannerIn : Language -> Int -> Html Msg
accomplishmentBannerIn lang gearCount =
    let
        green =
            Colors.resolveColor 2 16

        channel value =
            String.fromInt (round (value * 255))
    in
    div
        [ Attr.attribute "role" "status"
        , Attr.attribute "aria-live" "polite"
        , Attr.style "height" "2.25rem"
        , Attr.style "box-sizing" "border-box"
        , Attr.style "min-width" "0"
        , Attr.style "display" "flex"
        , Attr.style "align-items" "center"
        , Attr.style "padding" "0 1.25rem"
        , Attr.style "background" ("rgba(" ++ channel green.r ++ ", " ++ channel green.g ++ ", " ++ channel green.b ++ ", 0.95)")
        , Attr.style "border" "2px solid var(--color-brand-yellow)"
        , Attr.style "border-radius" "9999px"
        , Attr.style "color" "var(--color-text-on-dark)"
        , Attr.style "font-size" "0.875rem"
        , Attr.style "font-weight" "700"
        , Attr.style "white-space" "nowrap"
        , Attr.style "overflow" "hidden"
        , Attr.style "text-overflow" "ellipsis"
        , Attr.style "box-shadow" "0 10px 25px rgba(0, 0, 0, 0.6)"
        ]
        [ -- Keyed: a text change replaces the element, so a browser that has
          -- translated the old text cannot leave stale copies behind.
          let
            label =
                I18n.gearAllRotating lang gearCount
          in
          Keyed.node "span" [] [ ( label, span [] [ text label ] ) ]
        ]


{-| The studio canvas. While the machine is animated the turning gears are
drawn by the simulation (with the axles and parts riding on them) and their
static placements are hidden.
-}
viewCanvas : Model -> Html Core.Msg
viewCanvas model =
    let
        animated =
            if technicMode model && Animation.isAnimating { playing = model.playing, currentTime = model.currentTime } then
                model.animated

            else
                Animation.none

        studio =
            model.studio

        shown =
            if Set.isEmpty animated.sources then
                studio

            else
                { studio | viewport = Viewport.setHiddenSources animated.sources studio.viewport }

        floorEntities camera aspect =
            if model.floorEnabled then
                [ Floor.entity camera aspect ]

            else
                []
    in
    Core.viewWithExtra
        { width = model.windowWidth
        , height = model.windowHeight
        , extraEntities =
            \camera aspect ->
                floorEntities camera aspect
                    ++ (if Set.isEmpty animated.gears then
                            []

                        else
                            Simulation.gearEntitiesFor animated.gears camera studio.viewport.renderStyle aspect model.simulation
                                ++ Simulation.drivenEntitiesFor animated.gears camera studio.viewport.renderStyle aspect model.simulation
                       )
        }
        shown


{-| The context ring for the selected part (`Ring`) on wide screens. On narrow
screens (`isNarrow`) the context toolbar replaces the bottom palette in `narrowRow`.
-}
ringView : Model -> Html Msg
ringView model =
    if isNarrow model then
        text ""

    else
        case model.ringPart of
            Just id ->
                Ring.view (ringConfig model id)

            Nothing ->
                text ""


ringConfig : Model -> Int -> Ring.Config Msg
ringConfig model id =
    { part = partScreenRect model id
    , avoid = ringAvoid model
    , canvas = ( toFloat model.studio.viewport.width, toFloat model.studio.viewport.height )
    , free = model.free
    , glued = Core.selectionGlued model.studio
    , movable = Core.selectionMovable model.studio
    , canCut = Core.selectionMovable model.studio && Core.hasSelection model.studio
    , canCopy = Core.hasSelection model.studio
    , canPaste = Core.hasClipboard model.studio && not (competitionSetParticipant model)
    , canGroup = Core.canGroup model.studio && not (competitionSetParticipant model)
    , canUngroup = Core.canUngroup model.studio && not (competitionSetParticipant model)
    , step = model.stepSize
    , coarsePointer = model.coarsePointer || isNarrow model
    , onTurn = TurnSelection
    , onRaise = RaiseSelection
    , onLower = LowerSelection
    , onDelete = Delete
    , onGlue = ToggleGlue
    , onCut = Cut
    , onCopy = Copy
    , onPaste = Paste
    , onGroup = Group
    , onUngroup = Ungroup
    , onMove = MoveSelection
    , onStep = SetStepSize
    , noOp = NoOp
    , language = model.language
    }


{-| The first-selection hint, a small pill in the top-left bar that does not take
pointer events. Its words depend on whether the device is a touch screen.
-}
hintRow : Model -> Html Msg
hintRow model =
    case model.hint of
        Just _ ->
            div
                [ Attr.attribute "role" "status"
                , Attr.attribute "aria-live" "polite"
                , Attr.attribute "data-play-hint" ""
                , Attr.style "padding" "0.125rem 0.75rem"
                , Attr.style "border-radius" "9999px"
                , Attr.style "background" "rgba(5, 19, 29, 0.7)"
                , Attr.style "color" "var(--color-text-on-dark)"
                , Attr.style "font-size" "0.75rem"
                , Attr.style "font-weight" "500"
                , Attr.style "white-space" "nowrap"
                , Attr.style "pointer-events" "none"
                ]
                [ text (hintText model.language model.coarsePointer) ]

        Nothing ->
            text ""


hintText : Language -> Bool -> String
hintText lang coarse =
    case lang of
        Fi ->
            if coarse then
                "Kaksoisnapauta palikkaa liikuttaaksesi"

            else
                "Kaksoisnapsauta palikkaa liikuttaaksesi"

        En ->
            if coarse then
                "Double-tap a brick for moves"

            else
                "Double-click a brick for moves"


boolText : Bool -> String
boolText on =
    if on then
        "true"

    else
        "false"


{-| The dock: the free catalog in free building, nothing in a fixed model, else
the counted kit.
-}
viewDock : Model -> Html Msg
viewDock model =
    if model.free then
        freeDockView model

    else if List.isEmpty model.inventory then
        text ""

    else
        kitDockView model


{-| The counted kit: one picture card per kit item, its remaining count on the
image corner.
-}
kitDockView : Model -> Html Msg
kitDockView model =
    div
        [ Attr.attribute "role" "group"
        , Attr.attribute "aria-label"
            (if model.language == I18n.Fi then
                "Sarja"

             else
                "Kit"
            )
        , Attr.style "display" "flex"
        , Attr.style "align-items" "center"
        , Attr.style "gap" "0.5rem"
        , Attr.style "box-sizing" "border-box"
        , Attr.style "height" PartCard.compactPanelHeight
        , Attr.style "width" dockWidth
        , Attr.style "max-width" "100%"
        , Attr.style "overflow-x" "auto"
        , Attr.style "overflow-y" "hidden"
        , Attr.style "scrollbar-width" "none"
        , Attr.style "-ms-overflow-style" "none"
        , Attr.class "palette-scroll-x"
        , Attr.style "padding" "0.5rem"
        , Attr.style "background" "rgba(5, 19, 29, 0.9)"
        , Attr.style "backdrop-filter" "blur(12px)"
        , Attr.style "border-radius" "1rem"
        , Attr.style "border" "1px solid rgba(255, 255, 255, 0.15)"
        , Attr.style "box-shadow" "0 20px 25px -5px rgba(0, 0, 0, 0.5)"
        , Attr.style "pointer-events" "auto"
        , keepFocusOnCanvas
        ]
        (List.indexedMap (viewKitCard model (List.length model.inventory)) model.inventory)


{-| A kit item as a compact picture card. Its name, part number, colour and
count are in the tooltip and accessible name; the image corner shows "left/kit".
-}
viewKitCard : Model -> Int -> Int -> PartKitItem -> Html Msg
viewKitCard model total idx item =
    let
        remaining =
            remainingForItem model item

        name =
            kitItemName model item

        colourName =
            Colours.nameOf item.color

        isCursor =
            Gamepad.isConnected model.gamepad && modBy (max 1 total) model.dockCursor == idx
    in
    PartCard.compactView
        { imageUrl =
            Dict.get (PartCard.thumbnailKey item.part item.color) model.thumbnails
                |> Maybe.map .url
        , tooltip = name ++ " (" ++ partNumber item.part ++ ", " ++ colourName ++ ") — " ++ String.fromInt remaining ++ " of " ++ String.fromInt item.count ++ " available"
        , ariaLabel = "Add " ++ name ++ " (" ++ colourName ++ "), " ++ String.fromInt remaining ++ " of " ++ String.fromInt item.count ++ " left"
        , badge =
            Just
                { text = String.fromInt remaining ++ "/" ++ String.fromInt item.count
                , muted = remaining == 0
                }
        , onClick =
            if remaining > 0 then
                Just (AddPart item)

            else
                Nothing
        , attributes = keepFocusOnCanvas :: gamepadCursorAttrs isCursor
        }


{-| The free-building dock: the colour row on the left, then the tabs and the part
search above the cards of the visible tab (or the search results). The cards are
unlimited.
-}
freeDockView : Model -> Html Msg
freeDockView model =
    div
        [ Attr.style "display" "flex"
        , Attr.style "align-items" "stretch"
        , Attr.style "gap" "0.5rem"
        , Attr.style "box-sizing" "border-box"
        , Attr.style "height" PartCard.compactPanelHeight
        , Attr.style "width" dockWidth
        , Attr.style "min-width" "0"
        , Attr.style "max-width" "100%"
        , Attr.style "padding" "0.5rem"
        , Attr.style "background" "rgba(5, 19, 29, 0.92)"
        , Attr.style "backdrop-filter" "blur(12px)"
        , Attr.style "border-radius" "1rem"
        , Attr.style "border" "1px solid rgba(255, 255, 255, 0.15)"
        , Attr.style "box-shadow" "0 20px 25px -5px rgba(0, 0, 0, 0.5)"
        , Attr.style "pointer-events" "auto"
        , keepFocusOnCanvas
        ]
        [ colourRow model
        , div
            [ Attr.style "display" "flex"
            , Attr.style "flex-direction" "column"
            , Attr.style "gap" "0.375rem"
            , Attr.style "flex" "1 1 auto"
            , Attr.style "min-width" "0"
            ]
            [ div
                [ Attr.style "display" "flex"
                , Attr.style "align-items" "center"
                , Attr.style "gap" "0.375rem"
                , Attr.style "min-width" "0"
                ]
                [ if Gamepad.isConnected model.gamepad then
                    XboxHints.badgeSmall BtnLB

                  else
                    text ""
                , tabRow model
                , if Gamepad.isConnected model.gamepad then
                    XboxHints.badgeSmall BtnRB

                  else
                    text ""
                , searchField model
                ]
            , cardsRow model
            ]
        ]


{-| The colour row: the swatches of `paintColours`, two to a column, the chosen
one outlined. Parts added from the dock take this colour.
-}
colourRow : Model -> Html Msg
colourRow model =
    div
        [ Attr.attribute "role" "group"
        , Attr.attribute "aria-label"
            (if model.language == I18n.Fi then
                "Lisättävien osien väri"

             else
                "Colour of parts added"
            )
        , Attr.style "display" "grid"
        , Attr.style "grid-template-columns" "repeat(2, 1.125rem)"
        , Attr.style "grid-auto-rows" "1.125rem"
        , Attr.style "gap" "0.25rem"
        , Attr.style "max-height" "calc(100% - 0.25rem)"
        , Attr.style "overflow-y" "auto"
        , Attr.style "overflow-x" "hidden"
        , Attr.style "scrollbar-width" "none"
        , Attr.style "-ms-overflow-style" "none"
        , Attr.class "palette-scroll-y"
        , Attr.style "align-content" "start"
        , Attr.style "flex-shrink" "0"
        ]
        (List.map (swatch model.paintColour) paintColours)


swatch : Int -> Int -> Html Msg
swatch chosen code =
    let
        name =
            Colours.nameOf code

        isChosen =
            chosen == code
    in
    button
        [ onClick (SetPaintColour code)
        , Attr.attribute "aria-label" name
        , Attr.attribute "aria-pressed" (boolText isChosen)
        , Attr.title name
        , Attr.style "width" "1.125rem"
        , Attr.style "height" "1.125rem"
        , Attr.style "padding" "0"
        , Attr.style "border-radius" "9999px"
        , Attr.style "background" (swatchBackground code)
        , Attr.style "border"
            (if isChosen then
                "2px solid var(--color-brand-yellow)"

             else
                "1px solid rgba(255, 255, 255, 0.35)"
            )
        , Attr.style "cursor" "pointer"
        ]
        []


{-| A swatch's CSS colour, from the colour table the 3D view uses.
For metallic, chrome, and pearl finishes, applies a specular sheen gradient.
-}
swatchBackground : Int -> String
swatchBackground code =
    let
        rgba =
            Colors.resolveColor code 16

        rInt =
            round (rgba.r * 255)

        gInt =
            round (rgba.g * 255)

        bInt =
            round (rgba.b * 255)

        baseRgb =
            "rgb(" ++ String.fromInt rInt ++ ", " ++ String.fromInt gInt ++ ", " ++ String.fromInt bInt ++ ")"
    in
    case Colors.finishOf code of
        ColorData.Chrome ->
            let
                lightR =
                    String.fromInt (min 255 (round (rgba.r * 255 * 1.35 + 40)))

                lightG =
                    String.fromInt (min 255 (round (rgba.g * 255 * 1.35 + 40)))

                lightB =
                    String.fromInt (min 255 (round (rgba.b * 255 * 1.35 + 40)))

                lighterHighlight =
                    "rgb(" ++ lightR ++ ", " ++ lightG ++ ", " ++ lightB ++ ")"

                darkR =
                    String.fromInt (round (rgba.r * 255 * 0.65))

                darkG =
                    String.fromInt (round (rgba.g * 255 * 0.65))

                darkB =
                    String.fromInt (round (rgba.b * 255 * 0.65))

                darkerShade =
                    "rgb(" ++ darkR ++ ", " ++ darkG ++ ", " ++ darkB ++ ")"
            in
            "linear-gradient(135deg, " ++ lighterHighlight ++ " 0%, " ++ baseRgb ++ " 40%, " ++ darkerShade ++ " 75%, " ++ lighterHighlight ++ " 100%)"

        ColorData.Metal ->
            let
                lightR =
                    String.fromInt (min 255 (round (rgba.r * 255 * 1.25 + 25)))

                lightG =
                    String.fromInt (min 255 (round (rgba.g * 255 * 1.25 + 25)))

                lightB =
                    String.fromInt (min 255 (round (rgba.b * 255 * 1.25 + 25)))

                lighterHighlight =
                    "rgb(" ++ lightR ++ ", " ++ lightG ++ ", " ++ lightB ++ ")"

                darkR =
                    String.fromInt (round (rgba.r * 255 * 0.7))

                darkG =
                    String.fromInt (round (rgba.g * 255 * 0.7))

                darkB =
                    String.fromInt (round (rgba.b * 255 * 0.7))

                darkerShade =
                    "rgb(" ++ darkR ++ ", " ++ darkG ++ ", " ++ darkB ++ ")"
            in
            "linear-gradient(135deg, " ++ lighterHighlight ++ " 0%, " ++ baseRgb ++ " 45%, " ++ darkerShade ++ " 75%, " ++ lighterHighlight ++ " 100%)"

        ColorData.Pearl ->
            let
                lightR =
                    String.fromInt (min 255 (round (rgba.r * 255 * 1.2 + 20)))

                lightG =
                    String.fromInt (min 255 (round (rgba.g * 255 * 1.2 + 20)))

                lightB =
                    String.fromInt (min 255 (round (rgba.b * 255 * 1.2 + 20)))

                lighterHighlight =
                    "rgb(" ++ lightR ++ ", " ++ lightG ++ ", " ++ lightB ++ ")"

                darkR =
                    String.fromInt (round (rgba.r * 255 * 0.78))

                darkG =
                    String.fromInt (round (rgba.g * 255 * 0.78))

                darkB =
                    String.fromInt (round (rgba.b * 255 * 0.78))

                darkerShade =
                    "rgb(" ++ darkR ++ ", " ++ darkG ++ ", " ++ darkB ++ ")"
            in
            "linear-gradient(135deg, " ++ lighterHighlight ++ " 0%, " ++ baseRgb ++ " 50%, " ++ darkerShade ++ " 80%, " ++ lighterHighlight ++ " 100%)"

        _ ->
            if rgba.alpha < 0.99 then
                "rgba("
                    ++ String.fromInt rInt
                    ++ ", "
                    ++ String.fromInt gInt
                    ++ ", "
                    ++ String.fromInt bInt
                    ++ ", "
                    ++ String.fromFloat rgba.alpha
                    ++ ")"

            else
                baseRgb


{-| The free dock's tabs, in a row. The search results replace the cards while a
search is typed, and the tabs stay in place.
-}
tabRow : Model -> Html Msg
tabRow model =
    div
        [ Attr.attribute "role" "tablist"
        , Attr.attribute "aria-label" (I18n.paletteCategoryPicker model.language)
        , Attr.style "display" "flex"
        , Attr.style "align-items" "center"
        , Attr.style "gap" "0.25rem"
        , Attr.style "flex" "1 1 auto"
        , Attr.style "min-width" "0"
        , Attr.style "overflow-x" "auto"
        , Attr.style "overflow-y" "hidden"
        , Attr.style "scrollbar-width" "none"
        , Attr.style "-ms-overflow-style" "none"
        , Attr.class "scroll-none"
        ]
        (List.map (tabButton model.language model.activeTab) FreeCatalog.tabs)


tabButton : Language -> FreeCatalog.Tab -> FreeCatalog.Tab -> Html Msg
tabButton lang active tab =
    let
        isSelected =
            active == tab
    in
    button
        [ onClick (SetFreeTab tab)
        , Attr.attribute "role" "tab"
        , Attr.attribute "aria-selected" (boolText isSelected)
        , Attr.style "flex-shrink" "0"
        , Attr.style "padding" "0.25rem 0.5rem"
        , Attr.style "font-size" "0.75rem"
        , Attr.style "font-weight" "600"
        , Attr.style "line-height" "1.2"
        , Attr.style "white-space" "nowrap"
        , Attr.style "border" "none"
        , Attr.style "border-radius" "0.375rem"
        , Attr.style "background"
            (if isSelected then
                "var(--color-brand-yellow)"

             else
                "rgba(255, 255, 255, 0.08)"
            )
        , Attr.style "color"
            (if isSelected then
                "var(--color-brand)"

             else
                "var(--color-text-subtle)"
            )
        , Attr.style "cursor" "pointer"
        , Attr.style "transition" "all 150ms ease"
        , Attr.class "touch-target"
        ]
        [ text (tabLabelIn lang tab) ]


tabLabelIn : Language -> FreeCatalog.Tab -> String
tabLabelIn lang tab =
    case tab of
        FreeCatalog.BricksTab ->
            I18n.categoryBricks lang

        FreeCatalog.PlatesTab ->
            I18n.categoryPlates lang

        FreeCatalog.SlopesTab ->
            -- Shorter than I18n.categorySlopes ("Viistopalikat") so the tabs fit the dock.
            case lang of
                Fi ->
                    "Viistot"

                En ->
                    "Slopes"

        FreeCatalog.TilesTab ->
            I18n.categoryTiles lang

        FreeCatalog.BracketsTab ->
            -- Short label so the tabs fit the dock; same in both languages.
            "SNOT"

        FreeCatalog.MicroscaleTab ->
            -- Short label so the eight tabs fit the dock.
            case lang of
                Fi ->
                    "Mikro"

                En ->
                    "Micro"

        FreeCatalog.TechnicTab ->
            I18n.categoryTechnic lang

        FreeCatalog.VehiclesTab ->
            I18n.categoryVehicles lang


{-| The part search box. Typing searches the whole part library; a form field, so
no keyboard shortcut fires while it has the focus.
-}
searchField : Model -> Html Msg
searchField model =
    input
        [ Attr.type_ "search"
        , Attr.id "play-part-search"
        , Attr.attribute "aria-label" (I18n.paletteSearchAria model.language)
        , Attr.placeholder (I18n.paletteSearchPlaceholder model.language)
        , Attr.value model.search.query
        , onInput SearchInput
        , onFocus SearchOpened
        , Attr.style "width" "8.5rem"
        , Attr.style "min-width" "0"
        , Attr.style "flex-shrink" "1"
        , Attr.style "box-sizing" "border-box"
        , Attr.style "padding" "0.25rem 0.5rem"
        , Attr.style "font-size" "0.75rem"
        , Attr.style "border" "1px solid rgba(255, 255, 255, 0.2)"
        , Attr.style "border-radius" "0.375rem"
        , Attr.style "background" "rgba(255, 255, 255, 0.08)"
        , Attr.style "color" "var(--color-text-on-dark)"
        ]
        []


{-| The cards row: the tab's parts, or the search results, with a note while the
library loads, when it cannot be read, or when nothing matches.
-}
cardsRow : Model -> Html Msg
cardsRow model =
    let
        note message =
            [ div
                [ Attr.style "color" "var(--color-text-subtle)"
                , Attr.style "font-size" "0.8125rem"
                , Attr.style "white-space" "nowrap"
                , Attr.style "padding" "0 0.25rem"
                ]
                [ text message ]
            ]

        entries =
            freeEntries model

        renderFreeCards =
            List.indexedMap (freeCard model (List.length entries)) entries

        children =
            if notSearching model then
                renderFreeCards

            else
                case model.search.index of
                    NotLoaded ->
                        note (I18n.paletteLoading model.language)

                    Loading ->
                        note (I18n.paletteLoading model.language)

                    Failed reason ->
                        note ("No part library: " ++ reason ++ ".")

                    Loaded _ ->
                        case model.search.results of
                            [] ->
                                note ("No parts match \"" ++ String.trim model.search.query ++ "\".")

                            _ ->
                                renderFreeCards
    in
    div
        [ Attr.attribute "role" "group"
        , Attr.attribute "aria-label"
            (if model.language == I18n.Fi then
                "Osat"

             else
                "Parts"
            )
        , Attr.style "display" "flex"
        , Attr.style "align-items" "center"
        , Attr.style "gap" "0.5rem"
        , Attr.style "flex" "1 1 auto"
        , Attr.style "min-height" "0"
        , Attr.style "min-width" "0"
        , Attr.style "overflow-x" "auto"
        , Attr.style "overflow-y" "hidden"
        , Attr.style "scrollbar-width" "none"
        , Attr.style "-ms-overflow-style" "none"
        , Attr.class "palette-scroll-x"
        , Attr.style "padding" "0.125rem"
        ]
        children


{-| One free-dock part as a compact picture card, in the paint colour. Its name
and part number are in the tooltip and the accessible name.
-}
freeCard : Model -> Int -> Int -> FreeCatalog.Entry -> Html Msg
freeCard model total idx entry =
    let
        colourName =
            Colours.nameOf model.paintColour

        isCursor =
            Gamepad.isConnected model.gamepad && modBy (max 1 total) model.dockCursor == idx
    in
    PartCard.compactView
        { imageUrl = Maybe.map .url (Dict.get (PartCard.thumbnailKey entry.file model.paintColour) model.thumbnails)
        , tooltip = entry.name ++ " (" ++ partNumber entry.file ++ ", " ++ colourName ++ ")" ++ descriptionSuffix entry.description
        , ariaLabel = "Add " ++ entry.name ++ " (" ++ colourName ++ ")"
        , badge = Nothing
        , onClick = Just (AddFreePart { file = entry.file, color = model.paintColour, name = entry.name })
        , attributes = keepFocusOnCanvas :: gamepadCursorAttrs isCursor
        }


gamepadCursorAttrs : Bool -> List (Html.Attribute msg)
gamepadCursorAttrs isCursor =
    if isCursor then
        [ BuilderPad.cursorAttribute
        , Attr.style "outline" "3px solid #FAC80A"
        , Attr.style "outline-offset" "2px"
        , Attr.style "box-shadow" "0 0 12px rgba(250, 200, 10, 0.5)"
        ]

    else
        []


descriptionSuffix : String -> String
descriptionSuffix description =
    if String.isEmpty description then
        ""

    else
        " — " ++ description


{-| Clicking a toolbar, dock or pad button must not leave it focused: a focused
button takes Space for itself, so Space would undo or add a part instead of
playing and pausing.
-}
keepFocusOnCanvas : Html.Attribute Msg
keepFocusOnCanvas =
    Focus.keepFocusOnCanvas NoOp


{-| The shortcut or touch controls list. The Machine section is listed only in
Technic mode, where it applies. On touch devices or narrow screens, mobile/touch
controls are shown instead of keyboard shortcuts.
-}
helpRows : Model -> List ( String, List ( String, String ) )
helpRows model =
    let
        config =
            { free = model.free
            , technic = technicMode model
            , hasInventory = not (List.isEmpty model.inventory)
            }

        baseRows =
            if model.coarsePointer || isNarrow model then
                I18n.touchHelpRows model.language config

            else
                I18n.shortcutsHelpRows model.language config

        gamepadSection =
            case model.language of
                Fi ->
                    ( "Peliohjain (Xbox)"
                    , [ ( "Oikea sauva (RS)", "Kierrä kameraa" )
                      , ( "LT / RT", "Loitonna / lähennä kameraa (ei valintaa) tai laske / nosta" )
                      , ( "Vasen sauva (LS)", "Siirrä palikkaa (valinta) tai selaa palikoita & välilehtiä" )
                      , ( "D-Pad", "Selaa telakkaa (◀▶) tai väriä (▲▼)" )
                      , ( "A", "Lisää korostettu palikka" )
                      , ( "B", "Sulje kehä / poista valinta" )
                      , ( "X", "Poista valinta / tee uudelleen" )
                      , ( "Y", "Käännä (+suunta: 4-suuntakääntö) tai valitse viimeisin" )
                      , ( "View (⧉)", "Monista valinta (vapaa) / kumoa" )
                      , ( "L3", "Vaihda siirtoaskelta (1 nuppi / ½ nuppi / hieno)" )
                      , ( "R3", "Ryhmälukko tai sovita näkymä" )
                      , ( "LB / RB", "Vaihda palikkavälilehteä (vapaa) / selaa telakkaa (sarja)" )
                      , ( "Menu (≡)", "Avaa tai sulje ohje" )
                      ]
                    )

                En ->
                    ( "Controller (Xbox)"
                    , [ ( "Right Stick (RS)", "Orbit camera" )
                      , ( "LT / RT", "Zoom out / in (unselected) or lower / raise" )
                      , ( "Left Stick (LS)", "Nudge brick (selected) or cycle bricks & tabs" )
                      , ( "D-Pad", "Browse dock (◀▶) or cycle colour (▲▼)" )
                      , ( "A", "Add highlighted brick" )
                      , ( "B", "Close ring / deselect" )
                      , ( "X", "Delete selection / redo" )
                      , ( "Y", "Turn (+dir: 4-way turn/tip) or reselect last brick" )
                      , ( "View (⧉)", "Duplicate selection (free) / undo" )
                      , ( "L3", "Cycle move step (1 stud / ½ stud / fine)" )
                      , ( "R3", "Toggle group lock or fit view" )
                      , ( "LB / RB", "Switch catalog tab (free) / browse dock (kit)" )
                      , ( "Menu (≡)", "Toggle help" )
                      ]
                    )
    in
    baseRows ++ [ gamepadSection ]


{-| Privacy and Cloudflare data-retention notice for every Brick Play mode,
appended to the shortcut / touch help dialog.
-}
privacyHelpSections : Language -> List (Html Msg)
privacyHelpSections lang =
    let
        entry label body =
            li
                [ Attr.style "margin-bottom" "6px" ]
                [ strong [] [ text (label ++ ": ") ]
                , text body
                ]
    in
    case lang of
        Fi ->
            [ ShortcutHelp.section "Tietosuoja"
                [ ul
                    [ Attr.style "margin" "0"
                    , Attr.style "padding-left" "18px"
                    ]
                    [ entry "Oma rakentaminen"
                        "Rakennelmat pysyvät omalla laitteellasi. Selaimen tallennustilassa säilytetään vain asetuksia (kieli, vinkkitila, kaatumissuoja ja paikallinen osakuvien välimuisti); mitään ei lähetetä palvelimelle."
                    , entry "Jakolinkit (#b/...)"
                        "Koko rakennelma tai sarja pakataan osoitteen #-osaan, jota selain ei lähetä palvelimelle."
                    , entry "Live-rakentaminen ja Rinnakkaisleikki"
                        "Rakennelmat, pikkukuvat, animaation tila ja osallistujien nimet kulkevat suoraan laitteiden välillä salattuna WebRTC-yhteytenä. Cloudflaren välityspalvelin välittää vain yhteyden muodostuksen (ja tarvittaessa salatun TURN-välityksen); mitään ei tallenneta levylle, ja huoneen tila tyhjenee heti yhteyksien sulkeuduttua (tai 15 min kuluttua ilman isäntää)."
                    , entry "Kisa"
                        "Rakennelmat, pikkukuvat, valittu näyttönimi ja järjestäjän tunnus tallennetaan Cloudflaren Durable Object -tietokantaan kisan ajaksi. Osallistujien nimet ovat oletuksena piilossa katsojilta (vain järjestäjä näkee ne ennen paljastamista). Kaikki huoneen tiedot poistetaan automaattisesti 7 päivän kuluttua kisan päättymisestä (tai 2 tunnin kuluttua, jos kukaan ei liity). IP-osoitettasi käytetään vain muistissa väärinkäytösten rajoittamiseen (enintään 1 tunti epäonnistuneille järjestäjäkoodeille), eikä sitä koskaan kirjoiteta tietokantaan."
                    ]
                ]
            ]

        En ->
            [ ShortcutHelp.section "Privacy"
                [ ul
                    [ Attr.style "margin" "0"
                    , Attr.style "padding-left" "18px"
                    ]
                    [ entry "Local building"
                        "Builds stay on your device. Browser storage only keeps preferences (language, hint state, crash guard, and local part thumbnail cache); nothing is sent to a server."
                    , entry "Share links (#b/...)"
                        "The entire build or kit is packed into the URL # fragment, which browsers do not send to a server."
                    , entry "Live crafting & Side-by-side play"
                        "Builds, thumbnails, animation state, and participant names travel directly between devices over encrypted WebRTC. Our Cloudflare signaling server only relays connection setup (and encrypted TURN relay if needed); nothing is stored on disk, and room state clears immediately when connections close (or after 15 min without a host)."
                    , entry "Competition"
                        "Builds, thumbnails, chosen display name, and organizer label are stored in a Cloudflare Durable Object database during the competition. Participant names are hidden from spectators by default (only the host sees them until revealed). All room data is automatically deleted 7 days after the competition ends (or after 2 hours if nobody joins). Your IP address is used only in memory for abuse rate limiting (up to 1 hour for failed organizer codes) and is never written to the database."
                    ]
                ]
            ]


{-| Play or pause the machine. Highlighted while it runs, like the old
simulate toggle, so the state is visible at a glance.
-}
technicControls : Model -> Html Msg
technicControls model =
    div
        [ Attr.style "display" "flex"
        , Attr.style "align-items" "center"
        , Attr.style "gap" "0.375rem"
        ]
        [ motorControlGroup model
        , motorSelectorButton model
        ]


{-| Merged play/pause and motor speed slider control in a single compact pill.
Play and pause use universal symbols without text labels.
-}
motorControlGroup : Model -> Html Msg
motorControlGroup model =
    let
        speedInt =
            round model.motorSpeed

        speedLabel =
            if speedInt > 0 then
                "+" ++ String.fromInt speedInt

            else
                String.fromInt speedInt

        playTitle =
            if model.playing then
                I18n.headerPause model.language ++ " (Space)"

            else
                I18n.headerPlay model.language ++ " (Space)"
    in
    div
        [ Attr.attribute "data-testid" "motor-speed-control"
        , Attr.title ("Moottorin nopeus: " ++ speedLabel ++ " RPM (-60 ... +60, käännä suunta R-näppäimellä, käynnistä välilyönnillä)")
        , Attr.style "display" "inline-flex"
        , Attr.style "align-items" "center"
        , Attr.style "height" "2.25rem"
        , Attr.style "border-radius" "0.5rem"
        , Attr.style "background" "rgba(5, 19, 29, 0.85)"
        , Attr.style "border" "1px solid rgba(255, 255, 255, 0.15)"
        , Attr.style "color" "var(--color-text-on-dark)"
        , Attr.style "font-family" "var(--font-sans)"
        , Attr.style "font-size" "0.8125rem"
        , Attr.style "font-weight" "600"
        , Attr.style "pointer-events" "auto"
        , Attr.style "overflow" "hidden"
        ]
        [ button
            [ onClick TogglePlay
            , Attr.title playTitle
            , Attr.attribute "aria-label"
                (if model.playing then
                    I18n.headerPause model.language

                 else
                    I18n.headerPlay model.language
                )
            , Attr.attribute "aria-pressed"
                (if model.playing then
                    "true"

                 else
                    "false"
                )
            , Attr.attribute "data-testid" "play-pause-button"
            , Attr.style "display" "flex"
            , Attr.style "align-items" "center"
            , Attr.style "justify-content" "center"
            , Attr.style "width" "2.25rem"
            , Attr.style "height" "2.25rem"
            , Attr.style "padding" "0"
            , Attr.style "border" "none"
            , Attr.style "border-right" "1px solid rgba(255, 255, 255, 0.12)"
            , Attr.style "background"
                (if model.playing then
                    "var(--color-brand-yellow)"

                 else
                    "transparent"
                )
            , Attr.style "color"
                (if model.playing then
                    "var(--color-brand)"

                 else
                    "var(--color-text-on-dark)"
                )
            , Attr.style "cursor" "pointer"
            , Attr.style "transition" "all 150ms ease"
            , Attr.class "touch-target"
            ]
            [ if model.playing then
                Icon.featherSized 16 "pause"

              else
                Icon.featherSized 16 "play"
            ]
        , div
            [ Attr.style "display" "inline-flex"
            , Attr.style "align-items" "center"
            , Attr.style "gap" "0.375rem"
            , Attr.style "padding" "0 0.5rem"
            ]
            [ input
                [ Attr.type_ "range"
                , Attr.attribute "min" "-60"
                , Attr.attribute "max" "60"
                , Attr.attribute "step" "5"
                , Attr.value (String.fromInt speedInt)
                , onInput (\val -> SetMotorSpeed (String.toFloat val |> Maybe.withDefault 0.0))
                , Attr.style "width" "4.75rem"
                , Attr.style "cursor" "pointer"
                , Attr.style "accent-color" "var(--color-brand-yellow)"
                , Attr.attribute "aria-label" "Moottorin nopeus"
                , Attr.attribute "data-testid" "motor-speed-slider"
                ]
                []
            , span
                [ Attr.style "min-width" "3.5rem"
                , Attr.style "font-variant-numeric" "tabular-nums"
                , Attr.style "user-select" "none"
                , Attr.attribute "data-testid" "motor-speed-label"
                ]
                [ text (speedLabel ++ " RPM") ]
            ]
        ]


motorSelectorButton : Model -> Html Msg
motorSelectorButton model =
    if List.isEmpty model.machine.gears then
        text ""

    else
        let
            activeId =
                case model.requestedMotorIndex of
                    Just reqId ->
                        reqId

                    Nothing ->
                        model.machine.motorGearId
                            |> Maybe.withDefault 0

            specLabel =
                model.machine.gears
                    |> List.filter (\g -> g.id == activeId)
                    |> List.head
                    |> Maybe.map (\g -> String.fromInt g.spec.teeth ++ "T")
                    |> Maybe.withDefault ("#" ++ String.fromInt (activeId + 1))

            label =
                "⚡ " ++ specLabel

            nextId =
                nextMotorGear activeId model.machine.gears

            isHighlighted =
                model.motorHighlight /= Nothing
        in
        button
            [ onClick (SetMotorGear nextId)
            , Attr.title "Valitse moottoriratas (napsauta vaihtaaksesi)"
            , Attr.attribute "aria-label" "Valitse moottoriratas"
            , Attr.attribute "data-testid" "motor-selector-button"
            , Attr.style "height" "2.25rem"
            , Attr.style "padding" "0 0.75rem"
            , Attr.style "font-size" "0.8125rem"
            , Attr.style "font-weight" "600"
            , Attr.style "border" "1px solid rgba(255, 255, 255, 0.15)"
            , Attr.style "border-radius" "0.5rem"
            , Attr.style "background"
                (if isHighlighted then
                    "var(--color-brand-yellow)"

                 else
                    "rgba(5, 19, 29, 0.85)"
                )
            , Attr.style "color"
                (if isHighlighted then
                    "var(--color-brand)"

                 else
                    "var(--color-text-on-dark)"
                )
            , Attr.style "box-shadow"
                (if isHighlighted then
                    "0 0 12px rgba(255, 193, 7, 0.7)"

                 else
                    "none"
                )
            , Attr.style "cursor" "pointer"
            , Attr.style "pointer-events" "auto"
            , Attr.style "display" "inline-flex"
            , Attr.style "flex-shrink" "0"
            , Attr.style "align-items" "center"
            , Attr.style "justify-content" "center"
            , Attr.style "transition" "all 200ms ease"
            , Attr.class "touch-target"
            ]
            [ text label ]


nextMotorGear : Int -> List { a | id : Int } -> Maybe Int
nextMotorGear currentId gears =
    case gears of
        [] ->
            Nothing

        first :: _ ->
            let
                findNext list =
                    case list of
                        [] ->
                            Just first.id

                        g :: rest ->
                            if g.id == currentId then
                                case rest of
                                    next :: _ ->
                                        Just next.id

                                    [] ->
                                        Just first.id

                            else
                                findNext rest
            in
            findNext gears


hasBlockingModal : Model -> Bool
hasBlockingModal model =
    model.helpOpen
        || model.menuOpen
        || model.tidyOpen
        || model.shareModal
        /= Nothing
        || model.loadModal
        /= Nothing
        || model.snapshotModal
        /= Nothing


isReadOnlyBoard : Model -> Bool
isReadOnlyBoard model =
    model.viewerRoom /= Nothing || model.reverseHostRoom /= Nothing || competitionLocked model || competitionWatching model


tickGamepad : Float -> Model -> ( Model, Cmd Msg )
tickGamepad dtSec model =
    let
        pad =
            Gamepad.state model.gamepad
    in
    if not pad.connected then
        ( { model | gamepadRepeat = Nothing, yButtonState = BuilderPad.yIdle }, Cmd.none )

    else
        let
            blocked =
                hasBlockingModal model

            yawDelta =
                if not blocked && abs pad.rightX >= 0.05 then
                    pad.rightX * dtSec * 2.4

                else
                    0

            pitchDelta =
                if not blocked && abs pad.rightY >= 0.05 then
                    -pad.rightY * dtSec * 1.8

                else
                    0

            canZoom =
                not blocked && not (Core.hasSelection model.studio)

            ltEff =
                if canZoom && pad.lt > 0.08 then
                    pad.lt

                else
                    0

            rtEff =
                if canZoom && pad.rt > 0.08 then
                    pad.rt

                else
                    0

            zoomAxis =
                ltEff - rtEff

            zoomRatio =
                if abs zoomAxis > 0.001 then
                    e ^ (zoomAxis * dtSec * 1.4)

                else
                    0

            camModel =
                if yawDelta /= 0 || pitchDelta /= 0 || zoomRatio /= 0 then
                    { model | studio = Core.orbitCamera yawDelta pitchDelta zoomRatio model.studio }

                else
                    model
        in
        if blocked || isReadOnlyBoard camModel || pad.y then
            ( { camModel | gamepadRepeat = Nothing }, Cmd.none )

        else
            let
                ( nextRepeat, stepDir ) =
                    BuilderPad.tick dtSec pad camModel.gamepadRepeat

                repeated =
                    { camModel | gamepadRepeat = nextRepeat }
            in
            case stepDir of
                Just ( src, dir ) ->
                    applyGamepadDirection src dir repeated

                Nothing ->
                    ( repeated, Cmd.none )


handleGamepadUpdate : Gamepad.State -> Model -> ( Model, Cmd Msg )
handleGamepadUpdate raw model =
    if raw.slot /= 0 then
        ( model, Cmd.none )

    else
        let
            ( nextPad, edges ) =
                Gamepad.update raw model.gamepad

            pad =
                Gamepad.state nextPad

            updatedModel =
                { model | gamepad = nextPad }

            ( nextYState, shouldTapTurn ) =
                BuilderPad.releaseY pad.y updatedModel.yButtonState

            ( afterYRelease, releaseCmd ) =
                let
                    cleared =
                        { updatedModel | yButtonState = nextYState }
                in
                if shouldTapTurn && not (hasBlockingModal cleared) && not (isReadOnlyBoard cleared) && Core.hasSelection cleared.studio then
                    step (TurnSelection TurnRight) cleared

                else
                    ( cleared, Cmd.none )

            ( nextModel, actionCmd ) =
                if afterYRelease.helpOpen then
                    if edges.b || edges.back || edges.start then
                        step ToggleHelp afterYRelease

                    else
                        ( afterYRelease, Cmd.none )

                else if afterYRelease.menuOpen then
                    if edges.b || edges.start then
                        step CloseMenu afterYRelease

                    else
                        ( afterYRelease, Cmd.none )

                else if afterYRelease.tidyOpen then
                    if edges.b then
                        step CancelTidy afterYRelease

                    else if edges.a then
                        step ApplyTidy afterYRelease

                    else
                        ( afterYRelease, Cmd.none )

                else if afterYRelease.shareModal /= Nothing then
                    if edges.b then
                        step CloseShareModal afterYRelease

                    else
                        ( afterYRelease, Cmd.none )

                else if afterYRelease.loadModal /= Nothing then
                    if edges.b then
                        step CloseLoadModal afterYRelease

                    else
                        ( afterYRelease, Cmd.none )

                else if afterYRelease.snapshotModal /= Nothing then
                    if edges.b then
                        closeSnapshot afterYRelease

                    else
                        ( afterYRelease, Cmd.none )

                else if edges.start then
                    step ToggleHelp { afterYRelease | yButtonState = BuilderPad.yIdle, gamepadRepeat = Nothing }

                else if isReadOnlyBoard afterYRelease then
                    if edges.r3 then
                        step FitView afterYRelease

                    else
                        ( afterYRelease, Cmd.none )

                else if edges.lb then
                    if afterYRelease.free then
                        cycleFreeTab -1 { afterYRelease | yButtonState = BuilderPad.yIdle, gamepadRepeat = Nothing }

                    else
                        cycleDockCursor -1 { afterYRelease | yButtonState = BuilderPad.yIdle, gamepadRepeat = Nothing }

                else if edges.rb then
                    if afterYRelease.free then
                        cycleFreeTab 1 { afterYRelease | yButtonState = BuilderPad.yIdle, gamepadRepeat = Nothing }

                    else
                        cycleDockCursor 1 { afterYRelease | yButtonState = BuilderPad.yIdle, gamepadRepeat = Nothing }

                else
                    let
                        chordTurn =
                            if pad.y && Core.hasSelection afterYRelease.studio then
                                BuilderPad.edgeDirection edges
                                    |> Maybe.map (Tuple.second >> BuilderPad.yChordTurn)

                            else
                                Nothing
                    in
                    case chordTurn of
                        Just turnDir ->
                            step (TurnSelection turnDir) { afterYRelease | yButtonState = BuilderPad.markYChord afterYRelease.yButtonState, gamepadRepeat = Nothing }

                        Nothing ->
                            if edges.y then
                                if Core.hasSelection afterYRelease.studio then
                                    ( { afterYRelease | yButtonState = BuilderPad.pressY, gamepadRepeat = Nothing }, Cmd.none )

                                else
                                    reselectLastOrLatest afterYRelease

                            else if edges.back then
                                if Core.hasSelection afterYRelease.studio && afterYRelease.free then
                                    step Duplicate afterYRelease

                                else
                                    step Undo afterYRelease

                            else if edges.r3 then
                                if Core.groupLock afterYRelease.studio /= Core.GroupLockDisabled then
                                    step ToggleGroupLock afterYRelease

                                else
                                    step FitView afterYRelease

                            else if edges.l3 then
                                cycleStepSize afterYRelease

                            else if edges.a then
                                addHighlightedDockPart afterYRelease

                            else if edges.b then
                                -- B backs out (closes the ring, then deselects) and never edits:
                                -- undo is View's, so pressing B once too often is safe.
                                if afterYRelease.ringPart /= Nothing then
                                    step CloseRing afterYRelease

                                else if Core.hasSelection afterYRelease.studio then
                                    runCore (Core.update (Core.Select Set.empty)) afterYRelease

                                else
                                    ( afterYRelease, Cmd.none )

                            else if edges.x then
                                if Core.hasSelection afterYRelease.studio then
                                    step Delete afterYRelease

                                else if Core.canRedo afterYRelease.studio then
                                    step Redo afterYRelease

                                else
                                    ( afterYRelease, Cmd.none )

                            else if edges.rt then
                                if Core.hasSelection afterYRelease.studio then
                                    step RaiseSelection afterYRelease

                                else
                                    ( afterYRelease, Cmd.none )

                            else if edges.lt then
                                if Core.hasSelection afterYRelease.studio then
                                    step LowerSelection afterYRelease

                                else
                                    ( afterYRelease, Cmd.none )

                            else
                                case BuilderPad.edgeDirection edges of
                                    Just ( src, dir ) ->
                                        let
                                            ( dirModel, dirCmd ) =
                                                applyGamepadDirection src dir afterYRelease
                                        in
                                        ( { dirModel | gamepadRepeat = BuilderPad.arm ( src, dir ) }, dirCmd )

                                    Nothing ->
                                        ( afterYRelease, Cmd.none )
        in
        ( nextModel, Cmd.batch [ releaseCmd, actionCmd ] )


applyGamepadDirection : RepeatSource -> RepeatDir -> Model -> ( Model, Cmd Msg )
applyGamepadDirection source dir model =
    case source of
        FromDPad ->
            case dir of
                RepeatLeft ->
                    cycleDockCursor -1 model

                RepeatRight ->
                    cycleDockCursor 1 model

                RepeatUp ->
                    if model.free then
                        cycleDockColour -1 model

                    else
                        ( model, Cmd.none )

                RepeatDown ->
                    if model.free then
                        cycleDockColour 1 model

                    else
                        ( model, Cmd.none )

        FromStick ->
            if Core.hasSelection model.studio then
                step (MoveSelection (BuilderPad.directionToNudge dir)) model

            else
                case dir of
                    RepeatLeft ->
                        cyclePlacedBrick -1 model

                    RepeatRight ->
                        cyclePlacedBrick 1 model

                    RepeatUp ->
                        if model.free then
                            cycleFreeTab -1 model

                        else
                            cycleDockCursor -1 model

                    RepeatDown ->
                        if model.free then
                            cycleFreeTab 1 model

                        else
                            cycleDockCursor 1 model


cycleDockCursor : Int -> Model -> ( Model, Cmd Msg )
cycleDockCursor dir model =
    if model.free then
        let
            entries =
                freeEntries model

            count =
                List.length entries
        in
        if count <= 0 then
            ( model, Cmd.none )

        else
            let
                nextCursor =
                    modBy count (model.dockCursor + dir)

                nextModel =
                    { model | dockCursor = nextCursor }
            in
            case entries |> List.drop nextCursor |> List.head of
                Just entry ->
                    showToast entry.name nextModel

                Nothing ->
                    ( nextModel, Cmd.none )

    else
        let
            count =
                List.length model.inventory
        in
        if count <= 0 then
            ( model, Cmd.none )

        else
            let
                nextCursor =
                    modBy count (model.dockCursor + dir)

                nextModel =
                    { model | dockCursor = nextCursor }
            in
            case model.inventory |> List.drop nextCursor |> List.head of
                Just item ->
                    showToast (kitItemName nextModel item) nextModel

                Nothing ->
                    ( nextModel, Cmd.none )


addHighlightedDockPart : Model -> ( Model, Cmd Msg )
addHighlightedDockPart model =
    if model.free then
        let
            entries =
                freeEntries model

            count =
                List.length entries
        in
        if count <= 0 then
            ( model, Cmd.none )

        else
            case entries |> List.drop (modBy count model.dockCursor) |> List.head of
                Just entry ->
                    step (AddFreePart { file = entry.file, color = model.paintColour, name = entry.name }) model

                Nothing ->
                    ( model, Cmd.none )

    else
        let
            count =
                List.length model.inventory
        in
        if count <= 0 then
            ( model, Cmd.none )

        else
            case model.inventory |> List.drop (modBy count model.dockCursor) |> List.head of
                Just item ->
                    step (AddPart item) model

                Nothing ->
                    ( model, Cmd.none )


cycleFreeTab : Int -> Model -> ( Model, Cmd Msg )
cycleFreeTab dir model =
    let
        tabsList =
            FreeCatalog.tabs

        count =
            List.length tabsList

        curIdx =
            tabsList
                |> List.indexedMap Tuple.pair
                |> List.filter (\( _, t ) -> t == model.activeTab)
                |> List.head
                |> Maybe.map Tuple.first
                |> Maybe.withDefault 0

        nextTab =
            tabsList
                |> List.drop (modBy (max 1 count) (curIdx + dir))
                |> List.head
                |> Maybe.withDefault FreeCatalog.BricksTab

        ( nextModel, cmd ) =
            step (SetFreeTab nextTab) model

        ( toasted, toastCmd ) =
            showToast (FreeCatalog.tabLabel nextTab) nextModel
    in
    ( toasted, Cmd.batch [ cmd, toastCmd ] )


cycleDockColour : Int -> Model -> ( Model, Cmd Msg )
cycleDockColour dir model =
    let
        count =
            List.length paintColours

        curIdx =
            paintColours
                |> List.indexedMap Tuple.pair
                |> List.filter (\( _, c ) -> c == model.paintColour)
                |> List.head
                |> Maybe.map Tuple.first
                |> Maybe.withDefault 0

        nextCode =
            paintColours
                |> List.drop (modBy (max 1 count) (curIdx + dir))
                |> List.head
                |> Maybe.withDefault model.paintColour

        ( nextModel, cmd ) =
            step (SetPaintColour nextCode) model

        ( toasted, toastCmd ) =
            showToast (Colours.nameOf nextCode) nextModel
    in
    ( toasted, Cmd.batch [ cmd, toastCmd ] )


cyclePlacedBrick : Int -> Model -> ( Model, Cmd Msg )
cyclePlacedBrick dir model =
    let
        placements =
            Document.mainPlacements model.studio.document

        ids =
            List.map .id placements

        count =
            List.length ids
    in
    if count <= 0 then
        ( model, Cmd.none )

    else
        let
            idSet =
                Set.fromList ids

            anchorIds =
                if Set.isEmpty model.studio.selection then
                    Set.intersect model.lastSelectedIds idSet

                else
                    model.studio.selection

            anchorIdx =
                ids
                    |> List.indexedMap Tuple.pair
                    |> List.filter (\( _, id ) -> Set.member id anchorIds)
                    |> List.head
                    |> Maybe.map Tuple.first

            nextIdx =
                case anchorIdx of
                    Just idx ->
                        modBy count (idx + dir)

                    Nothing ->
                        if dir < 0 then
                            count - 1

                        else
                            0
        in
        case ids |> List.drop nextIdx |> List.head of
            Just targetId ->
                let
                    ( nextModel, cmd ) =
                        runCore (Core.update (Core.SelectOnly targetId)) model

                    ( toasted, toastCmd ) =
                        case placedLabelFor nextModel of
                            Just label ->
                                showToast label nextModel

                            Nothing ->
                                ( nextModel, Cmd.none )
                in
                ( rememberSelection toasted, Cmd.batch [ cmd, toastCmd ] )

            Nothing ->
                ( model, Cmd.none )


reselectLastOrLatest : Model -> ( Model, Cmd Msg )
reselectLastOrLatest model =
    let
        existingIds =
            Document.mainPlacements model.studio.document
                |> List.map .id
                |> Set.fromList

        retained =
            Set.intersect model.lastSelectedIds existingIds
    in
    if Set.isEmpty retained then
        cyclePlacedBrick -1 model

    else
        let
            ( nextModel, cmd ) =
                runCore (Core.update (Core.Select retained)) model

            ( toasted, toastCmd ) =
                case placedLabelFor nextModel of
                    Just label ->
                        showToast label nextModel

                    Nothing ->
                        ( nextModel, Cmd.none )
        in
        ( rememberSelection toasted, Cmd.batch [ cmd, toastCmd ] )


placedLabelFor : Model -> Maybe String
placedLabelFor model =
    Document.mainPlacements model.studio.document
        |> List.filter (\p -> Set.member p.id model.studio.selection)
        |> List.head
        |> Maybe.map (\p -> placedName model p.part p.color)


cycleStepSize : Model -> ( Model, Cmd Msg )
cycleStepSize model =
    let
        nextSize =
            Step.cycle model.stepSize

        label =
            case ( model.language, nextSize ) of
                ( Fi, Stud ) ->
                    "Askel: 1 nuppi"

                ( Fi, HalfStud ) ->
                    "Askel: ½ nuppi"

                ( Fi, Bit ) ->
                    "Askel: hieno"

                ( En, Stud ) ->
                    "Step: 1 stud"

                ( En, HalfStud ) ->
                    "Step: ½ stud"

                ( En, Bit ) ->
                    "Step: fine"

        ( nextModel, cmd ) =
            step (SetStepSize nextSize) model

        ( toasted, toastCmd ) =
            showToast label nextModel
    in
    ( toasted, Cmd.batch [ cmd, toastCmd ] )


{-| Main application program.
-}
main : Program Flags Model Msg
main =
    Browser.element
        { init = init
        , update = update
        , subscriptions = subscriptions
        , view = view
        }



-- ── Competition ("Kisa") ──────────────────────────────────────────────────────


{-| The build the share dialog links to.
-}
shareBuild : Model -> ShareModal.Build
shareBuild model =
    { baseUrl = model.baseUrl
    , free = model.free
    , document = model.studio.document
    , inventory = model.inventory
    }


mapCompetition : (Competition -> Competition) -> Model -> Model
mapCompetition change model =
    { model | competition = Maybe.map change model.competition }


competitionCommand : String -> List ( String, Encode.Value ) -> Cmd Msg
competitionCommand cmd fields =
    Ports.competitionCommand (Encode.object (( "cmd", Encode.string cmd ) :: fields))


{-| A competition participant may not build: before the start, after the end,
before being seated, or when turned away. Decided by the server's clock.
-}
competitionLocked : Model -> Bool
competitionLocked model =
    case model.competition of
        Just c ->
            Competition.participantLocked model.nowMillis c

        Nothing ->
            False


{-| A spectator or host: the board only ever shows someone's accepted build.
-}
competitionWatching : Model -> Bool
competitionWatching model =
    case model.competition of
        Just c ->
            c.role /= Competition.Participant

        Nothing ->
            False


competitionSeated : Model -> Bool
competitionSeated model =
    case model.competition of
        Just c ->
            c.role == Competition.Participant && c.status == Competition.Seated

        Nothing ->
            False


{-| Messages that come from the competition server or its clock; they may
replace the board even while the participant is locked out.
-}
isCompetitionMsg : Msg -> Bool
isCompetitionMsg msg =
    case msg of
        CompetitionEvent _ ->
            True

        CompetitionClock _ _ ->
            True

        CompetitionTick _ ->
            True

        InspectSeat _ ->
            True

        SpotlightSpin _ ->
            True

        _ ->
            False


{-| What a participant sends: the whole board with its glue while free
building, else the board with the competition's (unchanged) kit.
-}
competitionPayload : Model -> List Int
competitionPayload model =
    if model.free then
        Link.freeHash model.studio.document

    else
        Link.partialSetHash model.studio.document model.inventory


competitionModelCmd : Bool -> Model -> Cmd Msg
competitionModelCmd final model =
    competitionCommand "model"
        [ ( "bytes", Encode.list Encode.int (competitionPayload model) )
        , ( "final", Encode.bool final )
        ]


syncClock : Int -> Cmd Msg
syncClock serverTime =
    Task.perform (CompetitionClock serverTime) Time.now


{-| Handle a competition event (`BuildGame.eventDecoder`).
-}
competitionEvent : BuildGame.Event -> Model -> ( Model, Cmd Msg )
competitionEvent event model =
    case event of
        BuildGame.Created created ->
            ( { model | shareModal = Maybe.map (ShareModal.update (ShareModal.GameCreated created)) model.shareModal }
            , Cmd.none
            )

        BuildGame.CreateFailed code ->
            ( { model | shareModal = Maybe.map (ShareModal.update (ShareModal.GameCreateFailed code)) model.shareModal }
            , Cmd.none
            )

        _ ->
            case model.competition of
                Just c ->
                    competitionRoomEvent event c model

                Nothing ->
                    ( model, Cmd.none )


competitionRoomEvent : BuildGame.Event -> Competition -> Model -> ( Model, Cmd Msg )
competitionRoomEvent event c model =
    let
        set next =
            { model | competition = Just next }

        participant =
            c.role == Competition.Participant
    in
    case event of
        BuildGame.WelcomeEvent welcome ->
            let
                staged =
                    { c | stage = Maybe.withDefault c.stage welcome.stage }
                        -- A server without the names toggle sends every name
                        -- it may: show what arrives.
                        |> Competition.applyNames (Just (Maybe.withDefault True welcome.namesShown)) []

                next =
                    { staged
                        | kind = Just welcome.kind
                        , schedule = Just welcome.schedule
                        , status =
                            if participant then
                                c.status

                            else
                                Competition.Watching
                    }

                ( withBoard, boardCmd ) =
                    if participant && c.seat == Nothing then
                        applyCompetitionBytes welcome.starterBytes (set next)

                    else
                        ( set next, Cmd.none )
            in
            ( withBoard, Cmd.batch [ boardCmd, syncClock welcome.now ] )

        BuildGame.JoinedEvent joined ->
            let
                reconnected =
                    c.seat == Just joined.seat

                next =
                    { c
                        | status = Competition.Seated
                        , seat = Just joined.seat
                        , name = joined.name
                        , nameDraft = joined.name
                        , schedule = Just joined.schedule
                    }

                ( withBoard, boardCmd ) =
                    case ( reconnected, joined.bytes ) of
                        ( False, Just bytes ) ->
                            applyCompetitionBytes bytes (set next)

                        _ ->
                            -- A first seat keeps the starter from `welcome`; a
                            -- reconnect keeps the local board (newer than the
                            -- server's) and sends it again.
                            ( set next
                            , if reconnected && not (competitionLocked (set next)) then
                                competitionModelCmd False (set next)

                              else
                                Cmd.none
                            )
            in
            ( withBoard, Cmd.batch [ boardCmd, syncClock joined.now ] )

        BuildGame.Resync resync ->
            let
                ( withBoard, boardCmd ) =
                    applyCompetitionBytes resync.bytes model

                ( toasted, toastCmd ) =
                    showToast
                        (case model.language of
                            Fi ->
                                "Rakennelma palautettiin viimeisimpään hyväksyttyyn versioon"

                            En ->
                                "Your build was restored to the last accepted version"
                        )
                        withBoard
            in
            ( toasted, Cmd.batch [ boardCmd, toastCmd ] )

        BuildGame.SettingsChanged changed ->
            let
                updated =
                    set (Competition.applyNames changed.namesShown [] { c | schedule = Just changed.schedule })
            in
            case Competition.extendedBy changed.schedule changed.now c of
                Just minutes ->
                    let
                        ( toasted, toastCmd ) =
                            showToast (extendedText model.language minutes) updated
                    in
                    ( toasted, Cmd.batch [ syncClock changed.now, toastCmd ] )

                Nothing ->
                    ( updated, syncClock changed.now )

        BuildGame.Seat seatUpdate ->
            let
                next =
                    { c | seats = Competition.mergeSeat seatUpdate c.seats }
            in
            case ( c.inspected == Just seatUpdate.seat, seatUpdate.bytes ) of
                ( True, Just bytes ) ->
                    showReadOnlyBuild bytes (set next)

                _ ->
                    ( set next, Cmd.none )

        BuildGame.SeatRemoved seat ->
            ( set
                { c
                    | seats = Competition.removeSeat seat c.seats
                    , inspected =
                        if c.inspected == Just seat then
                            Nothing

                        else
                            c.inspected
                    , confirmKick =
                        if c.confirmKick == Just seat then
                            Nothing

                        else
                            c.confirmKick
                }
            , Cmd.none
            )

        BuildGame.CountsEvent counts ->
            ( set { c | counts = Just counts }, Cmd.none )

        BuildGame.StageEvent staged ->
            -- Frames on one socket arrive in order, so the latest stage wins
            -- (`v` can restart after the room object was evicted).
            ( set (Competition.applyNames staged.namesShown [] { c | stage = staged.stage }), Cmd.none )

        BuildGame.NamesEvent names ->
            ( set (Competition.applyNames names.shown names.names c), Cmd.none )

        BuildGame.HostOk ->
            ( set { c | role = Competition.Host }, Cmd.none )

        BuildGame.Accepted accepted ->
            ( set { c | saved = accepted.saved }, Cmd.none )

        BuildGame.SaveState saved ->
            ( set { c | saved = saved }, Cmd.none )

        BuildGame.NamePrompt stored ->
            ( set
                { c
                    | status = Competition.NeedName
                    , nameDraft =
                        if String.isEmpty (String.trim stored) then
                            c.nameDraft

                        else
                            stored
                }
            , Cmd.none
            )

        BuildGame.ErrorEvent err ->
            case err.code of
                "name_required" ->
                    ( set { c | status = Competition.NeedName }, Cmd.none )

                "full" ->
                    ( set { c | status = Competition.Full }, Cmd.none )

                "full_spectators" ->
                    ( set { c | status = Competition.Full }, Cmd.none )

                "ended" ->
                    if c.status == Competition.Seated then
                        ( model, Cmd.none )

                    else
                        ( set { c | status = Competition.Ended }, Cmd.none )

                "kicked" ->
                    ( set { c | status = Competition.Kicked }, Cmd.none )

                "not_found" ->
                    ( set { c | status = Competition.NotFound }, Cmd.none )

                "limit_reached" ->
                    showToast
                        (case model.language of
                            Fi ->
                                "Enimmäisaika " ++ String.fromInt BuildGame.maxBuildMinutes ++ " min täynnä"

                            En ->
                                String.fromInt BuildGame.maxBuildMinutes ++ "-minute limit reached"
                        )
                        model

                "invalid_state" ->
                    if Competition.phase model.nowMillis c == Just BuildGame.Finished then
                        showToast
                            (case model.language of
                                Fi ->
                                    "Aika ehti loppua"

                                En ->
                                    "Time already ran out"
                            )
                            model

                    else
                        ( model, Cmd.none )

                "forbidden" ->
                    showToast
                        (case model.language of
                            Fi ->
                                "Järjestäjän avain ei kelpaa"

                            En ->
                                "The host key is not valid"
                        )
                        model

                _ ->
                    ( model, Cmd.none )

        BuildGame.Status state ->
            ( set
                { c
                    | conn = state
                    , status =
                        case state of
                            "replaced" ->
                                Competition.Replaced

                            "not_found" ->
                                Competition.NotFound

                            "kicked" ->
                                Competition.Kicked

                            _ ->
                                c.status
                }
            , Cmd.none
            )

        _ ->
            ( model, Cmd.none )


{-| Put a server payload on a participant's board: the document, free building
or the counted kit (the server's, whatever the URL said), and glue editable only
while free building.
-}
applyPayload : HashPayload.Payload -> Model -> ( Model, Cmd Msg )
applyPayload payload model =
    let
        isFree =
            payload.mode == HashPayload.FreeBuilding

        inventory =
            if isFree then
                []

            else
                Maybe.withDefault [] payload.kit

        ( resetStudio, studioCmd, _ ) =
            Core.resetDocument payload.document model.studio

        studio =
            resetStudio
                |> Core.setGlueEditable isFree
                -- A set competition offers only its kit: no paste (plan §6.3).
                |> Core.setPasteEnabled isFree
                |> Core.clearSelection
    in
    ( withTechnicSettings { model | studio = studio, free = isFree, inventory = inventory, ringPart = Nothing }
    , Cmd.map StudioMsg studioCmd
    )


applyCompetitionBytes : List Int -> Model -> ( Model, Cmd Msg )
applyCompetitionBytes bytes model =
    case HashPayload.decodeBytes bytes of
        Just payload ->
            applyPayload payload model

        Nothing ->
            ( model, Cmd.none )


{-| Show someone's build read-only (every part glued).
-}
showReadOnlyBuild : List Int -> Model -> ( Model, Cmd Msg )
showReadOnlyBuild bytes model =
    let
        doc =
            HashPayload.decodeBytes bytes
                |> Maybe.map .document
                |> Maybe.withDefault Document.empty

        glued =
            List.foldl (\p acc -> Document.setGlued True p.id acc) doc (Document.placements doc)

        ( resetStudio, studioCmd, _ ) =
            Core.resetDocument glued model.studio
    in
    ( { model | studio = resetStudio |> Core.setGlueEditable False |> Core.clearSelection, ringPart = Nothing }
    , Cmd.map StudioMsg studioCmd
    )


{-| The competition clock ticks: remember the time, and when building time
runs out for a seated participant, drop the selection and send the final build.
-}
competitionTick : Int -> Model -> ( Model, Cmd Msg )
competitionTick local model =
    case model.competition of
        Just c ->
            let
                ticked =
                    { model | nowMillis = local }

                phase =
                    Competition.phase local c

                building =
                    case phase of
                        Just (BuildGame.Building _) ->
                            True

                        _ ->
                            False

                -- Back to building after the final push: the host's "+5 min"
                -- reached us after our clock had already passed the old end.
                -- The new end needs its own final push.
                seen =
                    { c
                        | sawBuilding = c.sawBuilding || (building && c.status == Competition.Seated)
                        , finalSent = c.finalSent && not building
                    }
            in
            if
                c.role
                    == Competition.Participant
                    && c.status
                    == Competition.Seated
                    && seen.sawBuilding
                    && not c.finalSent
                    && phase
                    == Just BuildGame.Finished
            then
                ( { ticked
                    | competition = Just { seen | finalSent = True }
                    , studio = Core.clearSelection ticked.studio
                    , ringPart = Nothing
                  }
                , competitionModelCmd True ticked
                )

            else
                ( { ticked | competition = Just seen }, Cmd.none )

        Nothing ->
            ( model, Cmd.none )



-- ── Stage and spotlight (phase 2 F0/F1) ───────────────────────────────────────


{-| How often the spotlight takes a newer model of the same build (the build
keeps its camera; a new seat refits).
-}
spotlightRefreshMs : Int
spotlightRefreshMs =
    10000


{-| Radians per millisecond the spotlight turns: one turn in about 16 s.
-}
spotlightSpinRate : Float
spotlightSpinRate =
    0.0004


withCmd : Cmd Msg -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
withCmd extra ( model, cmd ) =
    ( model, Cmd.batch [ cmd, extra ] )


andThenSpotlight : ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
andThenSpotlight ( model, cmd ) =
    syncSpotlight model |> withCmd cmd


{-| The seat the presentation shows large: in presentation mode (also the
host's own device), the stage on spotlight, after the waiting lobby, and some
seat featured.
-}
spotlightSeat : Model -> Competition -> Maybe Competition.SeatView
spotlightSeat model c =
    let
        started =
            case Competition.phase model.nowMillis c of
                Just (BuildGame.Building _) ->
                    True

                Just BuildGame.Finished ->
                    True

                _ ->
                    False
    in
    if c.presentation && c.role /= Competition.Participant && c.stage.view == CompetitionStage.SpotlightView && started then
        Competition.featured model.nowMillis c |> Maybe.andThen (\seat -> Dict.get seat c.seats)

    else
        Nothing


{-| Keep the 3D view on the featured build: a new seat loads and refits once
its parts are in; a newer model of the same seat reloads at most every
`spotlightRefreshMs`, keeping the turning camera.
-}
syncSpotlight : Model -> ( Model, Cmd Msg )
syncSpotlight model =
    case model.competition of
        Just c ->
            case spotlightSeat model c of
                Just seat ->
                    let
                        load refit =
                            showReadOnlyBuild seat.bytes
                                (mapCompetition
                                    (\comp ->
                                        { comp
                                            | spotlightShown = Just { seat = seat.seat, modelAt = seat.modelAt, at = model.nowMillis }
                                            , spotlightFit = refit || comp.spotlightFit
                                        }
                                    )
                                    model
                                )
                                |> andThenFit
                    in
                    case c.spotlightShown of
                        Just shown ->
                            if shown.seat /= seat.seat then
                                load True

                            else if shown.modelAt /= seat.modelAt && model.nowMillis - shown.at >= spotlightRefreshMs then
                                load False

                            else
                                spotlightFit model

                        Nothing ->
                            load True

                Nothing ->
                    if c.spotlightShown /= Nothing || c.spotlightFit then
                        ( mapCompetition (\comp -> { comp | spotlightShown = Nothing, spotlightFit = False }) model, Cmd.none )

                    else
                        ( model, Cmd.none )

        Nothing ->
            ( model, Cmd.none )


andThenFit : ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
andThenFit ( model, cmd ) =
    spotlightFit model |> withCmd cmd


{-| Frame a newly featured build once its parts have loaded (the bounds are
unknown until then).
-}
spotlightFit : Model -> ( Model, Cmd Msg )
spotlightFit model =
    case model.competition of
        Just c ->
            if c.spotlightFit && model.studio.viewport.modelBounds /= Nothing then
                let
                    ( fitted, fitCmd ) =
                        Core.fitView model.studio
                in
                ( mapCompetition (\comp -> { comp | spotlightFit = False }) { model | studio = fitted }
                , Cmd.map StudioMsg fitCmd
                )

            else
                ( model, Cmd.none )

        Nothing ->
            ( model, Cmd.none )


{-| One animation frame of the slowly turning spotlight (never with reduced
motion: then the subscription is off).
-}
spotlightSpin : Float -> Model -> ( Model, Cmd Msg )
spotlightSpin delta model =
    case model.competition |> Maybe.andThen (\c -> spotlightSeat model c) of
        Just _ ->
            let
                ( fitted, fitCmd ) =
                    spotlightFit model
            in
            if model.reducedMotion then
                ( fitted, fitCmd )

            else
                ( { fitted | studio = Core.orbitCamera (min 100 delta * spotlightSpinRate) 0 1 fitted.studio }, fitCmd )

        Nothing ->
            ( model, Cmd.none )


{-| A host's `stage_set` (the server checks the host key).
-}
hostStageCmd : Model -> List ( String, Encode.Value ) -> Cmd Msg
hostStageCmd model patch =
    case model.competition of
        Just c ->
            if Competition.isHost c then
                competitionCommand "stageSet" [ ( "patch", Encode.object patch ) ]

            else
                Cmd.none

        Nothing ->
            Cmd.none


competitionPhaseText : Language -> BuildGame.Phase -> String
competitionPhaseText lang phase =
    case ( lang, phase ) of
        ( Fi, BuildGame.Waiting ms ) ->
            "Alkaa " ++ BuildGame.formatCountdown ms ++ " kuluttua"

        ( En, BuildGame.Waiting ms ) ->
            "Starts in " ++ BuildGame.formatCountdown ms

        ( Fi, BuildGame.Building ms ) ->
            "Aikaa jäljellä " ++ BuildGame.formatCountdown ms

        ( En, BuildGame.Building ms ) ->
            "Time left " ++ BuildGame.formatCountdown ms

        ( Fi, BuildGame.Finished ) ->
            "Aika loppui"

        ( En, BuildGame.Finished ) ->
            "Time's up"


competitionPhaseColour : BuildGame.Phase -> String
competitionPhaseColour phase =
    case phase of
        BuildGame.Waiting _ ->
            "#2563eb"

        BuildGame.Building ms ->
            if ms <= 60000 then
                "#dc2626"

            else
                "#16a34a"

        BuildGame.Finished ->
            "#6b7280"


{-| A participant's countdown pill in the toolbar row.
-}
competitionTimerPill : Model -> Html Msg
competitionTimerPill model =
    case model.competition |> Maybe.andThen (\c -> Competition.phase model.nowMillis c |> Maybe.map (Tuple.pair c)) of
        Just ( c, phase ) ->
            if c.role == Competition.Participant then
                div
                    [ Attr.attribute "data-testid" "game-timer"
                    , Attr.style "display" "inline-flex"
                    , Attr.style "align-items" "center"
                    , Attr.style "gap" "6px"
                    , Attr.style "padding" "4px 10px"
                    , Attr.style "border-radius" "9999px"
                    , Attr.style "background" (competitionPhaseColour phase)
                    , Attr.style "color" "#ffffff"
                    , Attr.style "font-size" "13px"
                    , Attr.style "font-weight" "700"
                    , Attr.style "font-variant-numeric" "tabular-nums"
                    , Attr.style "pointer-events" "auto"
                    ]
                    [ FeatherIcons.clock |> FeatherIcons.withSize 14 |> FeatherIcons.toHtml [ Attr.attribute "aria-hidden" "true" ]
                    , text (competitionPhaseText model.language phase)
                    , competitionSaveState model c phase
                    , if String.isEmpty c.name then
                        text ""

                      else
                        -- Your own name, even while the host hides names from everyone else.
                        span
                            [ Attr.attribute "data-testid" "competition-own-name"
                            , Attr.style "font-weight" "600"
                            , Attr.style "opacity" "0.9"
                            ]
                            [ text ("· " ++ c.name) ]
                    ]

            else
                text ""

        Nothing ->
            text ""


{-| A participant's notice over the board while building is closed. Clicks pass
through to the 3D view, so the camera still moves.
-}
competitionOverlay : Model -> Html Msg
competitionOverlay model =
    case model.competition of
        Just c ->
            if c.role /= Competition.Participant then
                text ""

            else
                let
                    card ( fiTitle, fiBody ) ( enTitle, enBody ) =
                        case model.language of
                            Fi ->
                                overlayCard fiTitle fiBody

                            En ->
                                overlayCard enTitle enBody
                in
                case c.status of
                    Competition.Connecting ->
                        card ( "Yhdistetään kisaan…", "Hetki vain." ) ( "Joining the competition…", "Just a moment." )

                    Competition.NeedName ->
                        text ""

                    Competition.Full ->
                        card ( "Kisa on täynnä", "Kaikki paikat on jo varattu." ) ( "The competition is full", "Every seat is already taken." )

                    Competition.Ended ->
                        card ( "Kisa on päättynyt", "Uusia osallistujia ei enää oteta." ) ( "The competition has ended", "No new participants can join." )

                    Competition.Kicked ->
                        card ( "Sinut poistettiin kisasta", "Järjestäjä poisti paikkasi." ) ( "You were removed", "The host removed your seat." )

                    Competition.NotFound ->
                        card ( "Kisaa ei löydy", "Tarkista linkki." ) ( "Competition not found", "Check the link." )

                    Competition.Replaced ->
                        card ( "Kisa on auki toisessa ikkunassa", "Jatka rakentamista siellä." ) ( "Open in another window", "Keep building there." )

                    Competition.Watching ->
                        text ""

                    Competition.Seated ->
                        case Competition.phase model.nowMillis c of
                            Just (BuildGame.Waiting ms) ->
                                let
                                    minutes =
                                        Maybe.map (.buildMinutes >> String.fromInt) c.schedule |> Maybe.withDefault "?"
                                in
                                card
                                    ( BuildGame.formatCountdown ms, "Rakentaminen alkaa pian. Saat rakentaa " ++ minutes ++ " minuuttia." )
                                    ( BuildGame.formatCountdown ms, "Building starts soon. You will have " ++ minutes ++ " minutes." )

                            Just BuildGame.Finished ->
                                if c.saved then
                                    card ( "Aika loppui!", "Rakennelmasi on tallennettu." ) ( "Time's up!", "Your build is saved." )

                                else
                                    card ( "Aika loppui!", "Viimeisimmät muutokset eivät ehtineet tallentua." ) ( "Time's up!", "Your latest changes may not have been saved." )

                            _ ->
                                text ""

        Nothing ->
            text ""


overlayCard : String -> String -> Html Msg
overlayCard title body =
    div
        [ Attr.attribute "data-testid" "game-overlay"
        , Attr.attribute "role" "status"
        , Attr.attribute "aria-live" "polite"
        , Attr.style "position" "absolute"
        , Attr.style "inset" "0"
        , Attr.style "display" "flex"
        , Attr.style "align-items" "center"
        , Attr.style "justify-content" "center"
        , Attr.style "z-index" "15"
        , Attr.style "pointer-events" "none"
        , Attr.style "background" "color-mix(in srgb, #000 35%, transparent)"
        ]
        [ div
            [ Attr.style "display" "flex"
            , Attr.style "flex-direction" "column"
            , Attr.style "align-items" "center"
            , Attr.style "gap" "6px"
            , Attr.style "padding" "20px 28px"
            , Attr.style "max-width" "min(90vw, 26rem)"
            , Attr.style "border-radius" "12px"
            , Attr.style "background" "color-mix(in srgb, var(--color-brand) 92%, transparent)"
            , Attr.style "color" "var(--color-text-on-dark)"
            , Attr.style "text-align" "center"
            , Attr.style "box-shadow" "0 20px 25px -5px rgba(0, 0, 0, 0.4)"
            ]
            [ div
                [ Attr.attribute "data-testid" "game-overlay-title"
                , Attr.style "font-size" "28px"
                , Attr.style "font-weight" "700"
                , Attr.style "font-variant-numeric" "tabular-nums"
                ]
                [ text title ]
            , div [ Attr.style "font-size" "14px", Attr.style "opacity" "0.85" ] [ text body ]
            ]
        ]


{-| The name prompt a participant sees when the server needs a name.
-}
competitionNamePrompt : Model -> Html Msg
competitionNamePrompt model =
    case model.competition of
        Just c ->
            if c.role == Competition.Participant && c.status == Competition.NeedName then
                let
                    valid =
                        BuildGame.sanitizeName c.nameDraft /= Nothing

                    t fi en =
                        case model.language of
                            Fi ->
                                fi

                            En ->
                                en
                in
                div
                    [ Attr.attribute "data-testid" "name-prompt"
                    , Attr.style "position" "fixed"
                    , Attr.style "inset" "0"
                    , Attr.style "z-index" "60"
                    , Attr.style "display" "flex"
                    , Attr.style "align-items" "center"
                    , Attr.style "justify-content" "center"
                    , Attr.style "background" "rgba(0, 0, 0, 0.55)"
                    , Attr.style "padding" "16px"
                    ]
                    [ Html.form
                        [ Html.Events.onSubmit SubmitName
                        , Attr.attribute "role" "dialog"
                        , Attr.attribute "aria-modal" "true"
                        , Attr.attribute "aria-labelledby" "name-prompt-title"
                        , Attr.style "display" "flex"
                        , Attr.style "flex-direction" "column"
                        , Attr.style "gap" "12px"
                        , Attr.style "width" "min(100%, 22rem)"
                        , Attr.style "padding" "20px"
                        , Attr.style "border-radius" "12px"
                        , Attr.style "background" "var(--color-bg-page)"
                        , Attr.style "color" "var(--color-text-primary)"
                        , Attr.style "box-shadow" "0 20px 25px -5px rgba(0, 0, 0, 0.4)"
                        ]
                        [ h2 [ Attr.id "name-prompt-title", Attr.style "font-size" "18px", Attr.style "font-weight" "700", Attr.style "margin" "0" ]
                            [ text (t "Mikä on nimesi?" "What is your name?") ]
                        , p [ Attr.style "font-size" "13px", Attr.style "margin" "0", Attr.style "color" "var(--color-text-muted)" ]
                            [ text (t "Järjestäjä päättää, milloin nimet näytetään muille." "The host decides when names are shown to others.") ]
                        , input
                            [ Attr.type_ "text"
                            , Attr.attribute "data-testid" "name-input"
                            , Attr.attribute "aria-labelledby" "name-prompt-title"
                            , Attr.value c.nameDraft
                            , Attr.maxlength (BuildGame.maxNameLength * 2)
                            , Attr.autofocus True
                            , Attr.attribute "autocomplete" "nickname"
                            , onInput NameDraftChanged
                            , Attr.style "height" "40px"
                            , Attr.style "padding" "0 10px"
                            , Attr.style "border-radius" "6px"
                            , Attr.style "border" "1px solid var(--color-border-default)"
                            , Attr.style "font-size" "16px"
                            ]
                            []
                        , button
                            [ Attr.type_ "submit"
                            , Attr.attribute "data-testid" "name-submit"
                            , Attr.disabled (not valid)
                            , Attr.style "height" "40px"
                            , Attr.style "border" "none"
                            , Attr.style "border-radius" "6px"
                            , Attr.style "font-weight" "700"
                            , Attr.style "background" "var(--color-brand)"
                            , Attr.style "color" "var(--color-text-on-dark)"
                            , Attr.style "opacity"
                                (if valid then
                                    "1"

                                 else
                                    "0.6"
                                )
                            ]
                            [ text (t "Liity kisaan" "Join the competition") ]
                        ]
                    ]

            else
                text ""

        Nothing ->
            text ""


{-| The spectator / host grid of a competition: every seated participant's
thumbnail, name, seat and server-counted bricks. The host also starts, ends and
removes. Presentation mode fills the screen for a projector.
-}
viewCompetitionGrid : Model -> Competition -> Html Msg
viewCompetitionGrid model c =
    if c.presentation then
        viewPresentation model c

    else
        let
            t fi en =
                case model.language of
                    Fi ->
                        fi

                    En ->
                        en

            seats =
                Competition.displaySeats c

            isHost =
                c.role == Competition.Host
        in
        div
            [ Attr.attribute "data-testid" "competition-grid"
            , Attr.style "position" "fixed"
            , Attr.style "inset" "0"
            , Attr.style "overflow-y" "auto"
            , Attr.style "background" "var(--color-bg-dark)"
            , Attr.style "color" "var(--color-text-on-dark)"
            , Attr.style "font-family" "var(--font-sans)"
            , Attr.style "display" "flex"
            , Attr.style "flex-direction" "column"
            ]
            [ competitionGridHeader model c
            , if c.moreOpen && gridNarrow model then
                competitionMoreMenu model c

              else
                text ""
            , if isHost && c.remoteOpen then
                stageRemote model c

              else
                text ""
            , hostKeyMissingBanner model c
            , case c.status of
                Competition.NotFound ->
                    gridNotice (t "Kisaa ei löydy" "Competition not found") (t "Tarkista linkki." "Check the link.")

                Competition.Full ->
                    gridNotice (t "Katsojia on liikaa" "Too many spectators") (t "Yritä myöhemmin uudelleen." "Try again later.")

                _ ->
                    if List.isEmpty seats then
                        gridNotice (t "Odotetaan osallistujia…" "Waiting for participants…")
                            (t "Osallistujat liittyvät linkillä " "Participants join with " ++ Competition.participantUrl model.baseUrl c)

                    else
                        div
                            [ Attr.style "display" "grid"
                            , Attr.style "grid-template-columns" "repeat(auto-fill, minmax(200px, 1fr))"
                            , Attr.style "gap" "6px"
                            , Attr.style "padding" "6px"
                            ]
                            (List.map (competitionCard model c Nothing) seats)
            , competitionKickConfirm model c
            , case model.toast of
                Just toast ->
                    viewToast toast.message

                Nothing ->
                    text ""
            ]


{-| The grid's header. On a wide screen every action is a labelled button.
Under 640 px (the host's phone) it stays two short rows: the room, the timer and
a "more" button, then the host's start/end/+5 min and the remote; export, the
participant link and presentation mode move into the "more" menu, so the remote
sheet below is reachable one-handed.
-}
competitionGridHeader : Model -> Competition -> Html Msg
competitionGridHeader model c =
    let
        t =
            pickText model.language

        narrow =
            gridNarrow model

        isHost =
            c.role == Competition.Host

        remoteToggle =
            gridButtonWith
                [ Attr.attribute "aria-expanded"
                    (if c.remoteOpen then
                        "true"

                     else
                        "false"
                    )
                , Attr.attribute "aria-label" (t "Ohjaa esitystä" "Presentation remote")
                ]
                "stage-remote-toggle"
                FeatherIcons.sliders
                (if narrow then
                    t "Ohjaa" "Remote"

                 else
                    t "Ohjaa esitystä" "Presentation remote"
                )
                (Just ToggleRemote)

        hostRow =
            if isHost then
                [ competitionHostActions model c, remoteToggle ]

            else
                []
    in
    header
        [ Attr.style "position" "sticky"
        , Attr.style "top" "0"
        , Attr.style "z-index" "20"
        , Attr.style "display" "flex"
        , Attr.style "flex-wrap" "wrap"
        , Attr.style "align-items" "center"
        , Attr.style "gap" "8px 12px"
        , Attr.style "padding"
            (if narrow then
                "8px 12px"

             else
                "10px 16px"
            )
        , Attr.style "border-bottom" "1px solid rgba(255, 255, 255, 0.1)"
        , Attr.style "background" "color-mix(in srgb, var(--color-bg-dark) 95%, transparent)"
        ]
        (if narrow then
            [ competitionBadge model c
            , competitionPhasePill model c "13px"
            , div [ Attr.style "flex" "1" ] []
            , gridButtonWith
                [ Attr.attribute "aria-expanded"
                    (if c.moreOpen then
                        "true"

                     else
                        "false"
                    )
                , Attr.attribute "aria-controls" "competition-more-menu"
                , Attr.attribute "aria-label" (t "Lisää toimintoja" "More actions")
                , Attr.style "padding" "6px 10px"
                ]
                "competition-more-toggle"
                FeatherIcons.moreHorizontal
                ""
                (Just ToggleMoreActions)
            ]
                ++ (if isHost then
                        [ div
                            [ Attr.attribute "data-testid" "competition-host-row"
                            , Attr.style "flex-basis" "100%"
                            , Attr.style "display" "flex"
                            , Attr.style "flex-wrap" "wrap"
                            , Attr.style "gap" "8px"
                            ]
                            hostRow
                        ]

                    else
                        []
                   )

         else
            [ competitionBadge model c
            , competitionCountsLine model c
            , competitionPhasePill model c "14px"
            , namesPrivateHint model c
            , div [ Attr.style "flex" "1" ] []
            ]
                ++ hostRow
                ++ competitionSecondaryActions model c
        )


{-| The competition grid's phone layout (the remote's bottom sheet too).
-}
gridNarrow : Model -> Bool
gridNarrow model =
    model.windowWidth > 0 && model.windowWidth < 640


competitionBadge : Model -> Competition -> Html Msg
competitionBadge model c =
    span
        [ Attr.attribute "data-testid" "competition-badge"
        , Attr.style "padding" "4px 12px"
        , Attr.style "border" "1px solid rgba(255, 255, 255, 0.15)"
        , Attr.style "background" "rgba(255, 255, 255, 0.08)"
        , Attr.style "font-size" "12px"
        , Attr.style "font-weight" "700"
        , Attr.style "letter-spacing" "0.05em"
        ]
        [ text (pickText model.language "KISA · " "COMPETITION · " ++ c.room) ]


competitionCountsLine : Model -> Competition -> Html Msg
competitionCountsLine model c =
    span
        [ Attr.attribute "data-testid" "competition-counts"
        , Attr.style "font-size" "14px"
        , Attr.style "color" "rgba(255, 255, 255, 0.7)"
        ]
        [ text (competitionCountsText model.language c) ]


{-| Export, the participant link and presentation mode: header buttons on a
wide screen, the "more" menu on a phone.
-}
competitionSecondaryActions : Model -> Competition -> List (Html Msg)
competitionSecondaryActions model c =
    let
        t =
            pickText model.language
    in
    [ competitionExportButtons model c
    , gridButton "copy-competition-link" FeatherIcons.link (t "Kopioi osallistujan linkki" "Copy participant link") (CopyText (Competition.participantUrl model.baseUrl c))
    , gridButton "presentation-toggle" FeatherIcons.maximize (t "Esitystila" "Presentation") TogglePresentation
    ]


{-| The phone header's "more" menu: the counts, the host's names reminder and
the secondary actions.
-}
competitionMoreMenu : Model -> Competition -> Html Msg
competitionMoreMenu model c =
    div
        [ Attr.id "competition-more-menu"
        , Attr.attribute "data-testid" "competition-more-menu"
        , Attr.style "display" "flex"
        , Attr.style "flex-wrap" "wrap"
        , Attr.style "align-items" "center"
        , Attr.style "gap" "8px"
        , Attr.style "padding" "8px 12px"
        , Attr.style "border-bottom" "1px solid rgba(255, 255, 255, 0.1)"
        , Attr.style "background" "color-mix(in srgb, var(--color-bg-dark) 92%, white)"
        ]
        ([ div [ Attr.style "flex-basis" "100%", Attr.style "display" "flex", Attr.style "flex-wrap" "wrap", Attr.style "gap" "8px 12px", Attr.style "align-items" "center" ]
            [ competitionCountsLine model c, namesPrivateHint model c ]
         ]
            ++ competitionSecondaryActions model c
        )


{-| A reminder on the host's screen while names are hidden: the names on it are
for the host only (a projector opened in the browser that holds the host key
is a host screen, so it should be in presentation mode, which is neutral).
-}
namesPrivateHint : Model -> Competition -> Html Msg
namesPrivateHint model c =
    if c.role == Competition.Host && not c.namesShown then
        span
            [ Attr.attribute "data-testid" "names-private-hint"
            , Attr.style "display" "inline-flex"
            , Attr.style "align-items" "center"
            , Attr.style "gap" "6px"
            , Attr.style "font-size" "13px"
            , Attr.style "color" "#fde68a"
            ]
            [ FeatherIcons.eyeOff |> FeatherIcons.withSize 14 |> FeatherIcons.toHtml [ Attr.attribute "aria-hidden" "true" ]
            , text (pickText model.language "Vain sinä näet nimet" "Only you see the names")
            ]

    else
        text ""


competitionCountsText : Language -> Competition -> String
competitionCountsText lang c =
    let
        taken =
            Maybe.map .seatsTaken c.counts |> Maybe.withDefault (Dict.size c.seats)

        max =
            case ( c.counts, c.schedule ) of
                ( Just counts, _ ) ->
                    counts.maxParticipants

                ( Nothing, Just schedule ) ->
                    schedule.maxParticipants

                _ ->
                    0

        online =
            Maybe.map .online c.counts
                |> Maybe.withDefault (List.length (List.filter .online (Dict.values c.seats)))
    in
    case lang of
        Fi ->
            String.fromInt online ++ " paikalla · " ++ String.fromInt taken ++ " / " ++ String.fromInt max ++ " paikkaa"

        En ->
            String.fromInt online ++ " online · " ++ String.fromInt taken ++ " / " ++ String.fromInt max ++ " seats"


competitionPhasePill : Model -> Competition -> String -> Html Msg
competitionPhasePill model c fontSize =
    case Competition.phase model.nowMillis c of
        Just phase ->
            span
                [ Attr.attribute "data-testid" "competition-phase"
                , Attr.style "padding" "4px 12px"
                , Attr.style "border-radius" "6px"
                , Attr.style "background" (competitionPhaseColour phase)
                , Attr.style "color" "#ffffff"
                , Attr.style "font-weight" "700"
                , Attr.style "font-size" fontSize
                , Attr.style "font-variant-numeric" "tabular-nums"
                ]
                [ text (competitionPhaseText model.language phase) ]

        Nothing ->
            text ""


competitionHostActions : Model -> Competition -> Html Msg
competitionHostActions model c =
    let
        t fi en =
            case model.language of
                Fi ->
                    fi

                En ->
                    en
    in
    case Competition.phase model.nowMillis c of
        Just (BuildGame.Waiting _) ->
            gridButton "start-now" FeatherIcons.play (t "Aloita nyt" "Start now") StartNow

        Just (BuildGame.Building _) ->
            span [ Attr.style "display" "inline-flex", Attr.style "gap" "8px" ]
                [ competitionExtendButton model c
                , gridButton "end-now" FeatherIcons.square (t "Lopeta nyt" "End now") EndNow
                ]

        _ ->
            text ""


{-| The host's "+5 min" button while building; disabled with a hint at the
120-minute cap.
-}
competitionExtendButton : Model -> Competition -> Html Msg
competitionExtendButton model c =
    let
        label =
            "+" ++ String.fromInt Competition.extendMinutes ++ " min"
    in
    case Competition.extendState model.nowMillis c of
        Competition.ExtendEnabled ->
            gridButtonWith [ Attr.title (extendedText model.language Competition.extendMinutes) ] "extend-time" FeatherIcons.plusCircle label (Just ExtendTime)

        Competition.ExtendAtLimit ->
            gridButtonWith
                [ Attr.title
                    (case model.language of
                        Fi ->
                            "Enimmäisaika " ++ String.fromInt BuildGame.maxBuildMinutes ++ " min täynnä"

                        En ->
                            String.fromInt BuildGame.maxBuildMinutes ++ "-minute limit reached"
                    )
                ]
                "extend-time"
                FeatherIcons.plusCircle
                label
                Nothing

        Competition.ExtendHidden ->
            text ""


extendedText : Language -> Int -> String
extendedText lang minutes =
    case lang of
        Fi ->
            "Lisäaikaa " ++ String.fromInt minutes ++ " minuuttia!"

        En ->
            String.fromInt minutes
                ++ (if minutes == 1 then
                        " more minute!"

                    else
                        " more minutes!"
                   )


{-| Export buttons: the host at any time, spectators after the end.
-}
competitionExportButtons : Model -> Competition -> Html Msg
competitionExportButtons model c =
    if Competition.canExport model.nowMillis c then
        let
            t fi en =
                case model.language of
                    Fi ->
                        fi

                    En ->
                        en
        in
        span [ Attr.style "display" "inline-flex", Attr.style "flex-wrap" "wrap", Attr.style "gap" "8px" ]
            [ gridButton "export-mpd" FeatherIcons.download (t "Lataa kaikki (.mpd)" "Download all (.mpd)") ExportMpd
            , gridButton "export-contact-sheet" FeatherIcons.image (t "Lataa kuvakooste (.png)" "Download contact sheet (.png)") ExportContactSheet
            ]

    else
        text ""


exportTitle : Language -> Competition -> String
exportTitle lang c =
    case lang of
        Fi ->
            "Palikkakisa " ++ c.room

        En ->
            "Brick competition " ++ c.room


exportMpdCmd : Language -> Competition -> Cmd Msg
exportMpdCmd lang c =
    let
        mpd =
            CompetitionExport.toMpd
                { title = exportTitle lang c
                , room = c.room
                , entries =
                    Competition.exportEntries lang c
                        -- The display number while names are hidden (see `exportEntries`).
                        |> List.map (\e -> { seat = e.number, label = e.label, bytes = e.bytes })
                }
    in
    competitionCommand "downloadText"
        [ ( "filename", Encode.string ("kisa-" ++ c.room ++ ".mpd") )
        , ( "text", Encode.string mpd )
        , ( "mime", Encode.string "text/plain" )
        ]


contactSheetCmd : Language -> Competition -> Cmd Msg
contactSheetCmd lang c =
    let
        entries =
            Competition.exportEntries lang c

        count =
            List.length entries
    in
    competitionCommand "contactSheet"
        [ ( "filename", Encode.string ("kisa-" ++ c.room ++ ".png") )
        , ( "title", Encode.string (exportTitle lang c) )
        , ( "subtitle"
          , Encode.string
                (case lang of
                    Fi ->
                        String.fromInt count ++ " rakennelmaa"

                    En ->
                        String.fromInt count ++ " builds"
                )
          )
        , ( "locale"
          , Encode.string
                (case lang of
                    Fi ->
                        "fi-FI"

                    En ->
                        "en-GB"
                )
          )
        , ( "entries"
          , Encode.list
                (\e ->
                    Encode.object
                        [ ( "label", Encode.string e.label )
                        , ( "detail"
                          , Encode.string
                                (if c.namesShown then
                                    "#" ++ String.fromInt e.seat ++ " · " ++ bricksText lang e.bricks

                                 else
                                    -- The seat number tells the join order: not while names are hidden.
                                    bricksText lang e.bricks
                                )
                          )
                        , ( "thumb", Encode.string e.thumbnail )
                        ]
                )
                entries
          )
        ]


gridButton : String -> FeatherIcons.Icon -> String -> Msg -> Html Msg
gridButton testId icon label msg =
    gridButtonWith [] testId icon label (Just msg)


{-| A header button; `Nothing` renders it disabled.
-}
gridButtonWith : List (Html.Attribute Msg) -> String -> FeatherIcons.Icon -> String -> Maybe Msg -> Html Msg
gridButtonWith extra testId icon label maybeMsg =
    let
        enabled =
            case maybeMsg of
                Just _ ->
                    True

                Nothing ->
                    False
    in
    button
        ([ Attr.type_ "button"
         , Attr.attribute "data-testid" testId
         , case maybeMsg of
            Just msg ->
                onClick msg

            Nothing ->
                Attr.disabled True
         , Attr.style "opacity"
            (if enabled then
                "1"

             else
                "0.5"
            )
         , Attr.style "cursor"
            (if enabled then
                "pointer"

             else
                "not-allowed"
            )
         , Attr.style "display" "inline-flex"
         , Attr.style "align-items" "center"
         , Attr.style "gap" "6px"
         , Attr.style "min-height" "36px"
         , Attr.style "padding" "6px 12px"
         , Attr.style "border-radius" "6px"
         , Attr.style "border" "1px solid rgba(255, 255, 255, 0.25)"
         , Attr.style "background" "rgba(255, 255, 255, 0.08)"
         , Attr.style "color" "var(--color-text-on-dark)"
         , Attr.style "font-size" "13px"
         , Attr.style "font-weight" "600"
         ]
            ++ extra
        )
        [ icon |> FeatherIcons.withSize 16 |> FeatherIcons.toHtml [ Attr.attribute "aria-hidden" "true" ], text label ]


{-| `#/game/ROOM/host` on a device without the host key: the page works as the
spectator view and says how to become the host.
-}
hostKeyMissingBanner : Model -> Competition -> Html Msg
hostKeyMissingBanner model c =
    if c.hostKeyMissing && c.role /= Competition.Host then
        div
            [ Attr.attribute "data-testid" "competition-host-key-missing"
            , Attr.attribute "role" "status"
            , Attr.style "display" "flex"
            , Attr.style "align-items" "flex-start"
            , Attr.style "gap" "10px"
            , Attr.style "margin" "8px 12px 0"
            , Attr.style "padding" "10px 14px"
            , Attr.style "border-radius" "8px"
            , Attr.style "border" "1px solid rgba(253, 230, 138, 0.4)"
            , Attr.style "background" "rgba(253, 230, 138, 0.08)"
            , Attr.style "color" "#fde68a"
            , Attr.style "font-size" "14px"
            , Attr.style "line-height" "1.4"
            ]
            [ FeatherIcons.key |> FeatherIcons.withSize 16 |> FeatherIcons.toHtml [ Attr.attribute "aria-hidden" "true", Attr.style "flex" "none", Attr.style "margin-top" "2px" ]
            , div []
                [ strong [] [ text (pickText model.language "Järjestäjän avain puuttuu tältä laitteelta." "Host key missing on this device.") ]
                , text " "
                , text
                    (pickText model.language
                        "Avaa järjestäjän linkki jakoikkunasta. Siihen asti näet kisan katsojana."
                        "Open the host link from the share dialog. Until then you see the competition as a spectator."
                    )
                ]
            ]

    else
        text ""


gridNotice : String -> String -> Html Msg
gridNotice title body =
    div
        [ Attr.attribute "data-testid" "grid-waiting-state"
        , Attr.style "margin" "auto"
        , Attr.style "max-width" "28rem"
        , Attr.style "padding" "32px"
        , Attr.style "text-align" "center"
        , Attr.style "background" "rgba(255, 255, 255, 0.04)"
        , Attr.style "border" "1px solid rgba(255, 255, 255, 0.1)"
        , Attr.style "overflow-wrap" "anywhere"
        ]
        [ h2 [ Attr.style "font-size" "20px", Attr.style "font-weight" "700" ] [ text title ]
        , p [ Attr.style "font-size" "14px", Attr.style "color" "rgba(255, 255, 255, 0.65)" ] [ text body ]
        ]


competitionCard : Model -> Competition -> Maybe Int -> Competition.SeatView -> Html Msg
competitionCard model c width seat =
    div
        (case width of
            Just w ->
                [ Attr.style "width" (String.fromInt w ++ "px") ]

            Nothing ->
                []
        )
        [ viewBuildCard model
            { attributes =
                [ Attr.attribute "data-testid" "competition-card"
                , Attr.attribute "data-seat" (String.fromInt seat.seat)
                , Attr.attribute "data-online"
                    (if seat.online then
                        "true"

                     else
                        "false"
                    )
                ]
            , dimmed = not seat.online
            , name = Competition.gridLabel model.language c seat
            , bricks = seat.bricks
            , thumbnail = seat.thumbnail
            , online = seat.online
            , onInspect = InspectSeat (Just seat.seat)
            , remove =
                if c.role == Competition.Host && not c.presentation then
                    Just
                        { label =
                            case model.language of
                                Fi ->
                                    "Poista osallistuja"

                                En ->
                                    "Remove participant"
                        , testId = "kick-seat-btn"
                        , msg = KickSeat seat.seat
                        }

                else
                    Nothing
            , labelPx = Maybe.map (\w -> clamp 12 32 (w // 12)) width
            }
        ]


competitionKickConfirm : Model -> Competition -> Html Msg
competitionKickConfirm model c =
    case c.confirmKick |> Maybe.andThen (\seat -> Dict.get seat c.seats) of
        Just seat ->
            let
                t fi en =
                    case model.language of
                        Fi ->
                            fi

                        En ->
                            en
            in
            div
                [ Attr.attribute "data-testid" "kick-confirm"
                , Attr.style "position" "fixed"
                , Attr.style "inset" "0"
                , Attr.style "z-index" "60"
                , Attr.style "display" "flex"
                , Attr.style "align-items" "center"
                , Attr.style "justify-content" "center"
                , Attr.style "background" "rgba(0, 0, 0, 0.55)"
                ]
                [ div
                    [ Attr.attribute "role" "dialog"
                    , Attr.attribute "aria-modal" "true"
                    , Attr.style "display" "flex"
                    , Attr.style "flex-direction" "column"
                    , Attr.style "gap" "12px"
                    , Attr.style "padding" "20px"
                    , Attr.style "border-radius" "12px"
                    , Attr.style "width" "min(90vw, 22rem)"
                    , Attr.style "background" "var(--color-bg-page)"
                    , Attr.style "color" "var(--color-text-primary)"
                    ]
                    [ p [ Attr.style "margin" "0", Attr.style "font-weight" "600" ]
                        [ text (t "Poistetaanko " "Remove " ++ Competition.gridLabel model.language c seat ++ t " kisasta? Paikka vapautuu, eikä sama laite voi palata." " from the competition? The seat is freed and the same device cannot come back.") ]
                    , div [ Attr.style "display" "flex", Attr.style "gap" "8px", Attr.style "justify-content" "flex-end" ]
                        [ button [ Attr.type_ "button", Attr.attribute "data-testid" "kick-cancel", onClick (ConfirmKick Nothing), Attr.style "min-height" "36px", Attr.style "padding" "6px 12px" ]
                            [ text (t "Peruuta" "Cancel") ]
                        , button
                            [ Attr.type_ "button"
                            , Attr.attribute "data-testid" "kick-confirm-btn"
                            , onClick (ConfirmKick (Just seat.seat))
                            , Attr.style "min-height" "36px"
                            , Attr.style "padding" "6px 12px"
                            , Attr.style "background" "#dc2626"
                            , Attr.style "color" "#ffffff"
                            , Attr.style "border" "none"
                            , Attr.style "border-radius" "6px"
                            , Attr.style "font-weight" "700"
                            ]
                            [ text (t "Poista" "Remove") ]
                        ]
                    ]
                ]

        Nothing ->
            text ""


{-| Presentation mode: dark, full screen, a big timer, every card fitted to the
screen without scrolling (`BuildGame.fitGrid`). While waiting it shows a big QR
code of the participant link and the seat count; while building, a small one in
the corner.
-}
viewPresentation : Model -> Competition -> Html Msg
viewPresentation model c =
    let
        width =
            max 320 model.windowWidth

        height =
            max 240 model.windowHeight

        timerPx =
            max 40 (height // 10)

        headerPx =
            timerPx + 32

        pad =
            12

        seats =
            Competition.displaySeats c

        phase =
            Competition.phase model.nowMillis c

        url =
            Competition.participantUrl model.baseUrl c

        shortUrl =
            url |> String.replace "https://" "" |> String.replace "http://" ""

        fit =
            BuildGame.fitGrid
                { count = List.length seats
                , width = width - 2 * pad
                , height = height - headerPx - 2 * pad
                , aspect = 4 / 3
                , labelPx = 0
                , gap = 8
                }

        waiting =
            case phase of
                Just (BuildGame.Waiting _) ->
                    True

                Nothing ->
                    True

                _ ->
                    False

        building =
            case phase of
                Just (BuildGame.Building _) ->
                    True

                _ ->
                    False

        spotlight =
            spotlightSeat model c
    in
    div
        [ Attr.attribute "data-testid" "competition-presentation"
        , Attr.attribute "data-stage-view"
            (case spotlight of
                Just _ ->
                    "spotlight"

                Nothing ->
                    "grid"
            )
        , Attr.style "position" "fixed"
        , Attr.style "inset" "0"
        , Attr.style "overflow" "hidden"
        , Attr.style "background" "#05131d"
        , Attr.style "color" "#ffffff"
        , Attr.style "font-family" "var(--font-sans)"
        , Attr.style "display" "flex"
        , Attr.style "flex-direction" "column"
        ]
        [ case spotlight of
            Just _ ->
                div
                    [ Attr.attribute "data-testid" "spotlight-canvas"
                    , Attr.style "position" "absolute"
                    , Attr.style "inset" "0"
                    , Attr.style "z-index" "0"
                    ]
                    [ Html.map StudioMsg (viewCanvas model) ]

            Nothing ->
                text ""
        , header
            [ Attr.style "height" (String.fromInt headerPx ++ "px")
            , Attr.style "position" "relative"
            , Attr.style "z-index" "2"
            , Attr.style "background"
                (case spotlight of
                    Just _ ->
                        "linear-gradient(rgba(5, 19, 29, 0.85), rgba(5, 19, 29, 0))"

                    Nothing ->
                        "transparent"
                )
            , Attr.style "display" "flex"
            , Attr.style "align-items" "center"
            , Attr.style "gap" "24px"
            , Attr.style "padding" "0 16px"
            , Attr.style "flex-shrink" "0"
            ]
            [ div
                [ Attr.attribute "data-testid" "presentation-timer"
                , Attr.style "font-size" (String.fromInt timerPx ++ "px")
                , Attr.style "font-weight" "800"
                , Attr.style "font-variant-numeric" "tabular-nums"
                , Attr.style "line-height" "1"
                , Attr.style "color"
                    (case phase of
                        Just (BuildGame.Building ms) ->
                            if ms <= 60000 then
                                "#f87171"

                            else
                                "#ffffff"

                        _ ->
                            "#ffffff"
                    )
                ]
                [ text
                    (case phase of
                        Just (BuildGame.Waiting ms) ->
                            BuildGame.formatCountdown ms

                        Just (BuildGame.Building ms) ->
                            BuildGame.formatCountdown ms

                        Just BuildGame.Finished ->
                            competitionPhaseText model.language BuildGame.Finished

                        Nothing ->
                            "–:––"
                    )
                ]
            , div [ Attr.style "display" "flex", Attr.style "flex-direction" "column", Attr.style "gap" "4px" ]
                [ case phase of
                    -- After the end the big timer already says "Time's up".
                    Just BuildGame.Finished ->
                        text ""

                    _ ->
                        div
                            [ Attr.attribute "data-testid" "presentation-phase"
                            , Attr.style "font-size" (String.fromInt (max 14 (timerPx // 3)) ++ "px")
                            , Attr.style "font-weight" "700"
                            ]
                            [ text (Maybe.map (competitionPhaseText model.language) phase |> Maybe.withDefault "") ]
                , div [ Attr.attribute "data-testid" "presentation-counts", Attr.style "font-size" (String.fromInt (max 12 (timerPx // 4)) ++ "px"), Attr.style "opacity" "0.75" ]
                    [ text (competitionCountsText model.language c) ]
                ]
            , div [ Attr.style "flex" "1" ] []
            , if building then
                presentationQrBadge (timerPx + 8) url

              else
                text ""
            , -- The host presenting from their own device can still add time.
              competitionExtendButton model c
            , button
                [ Attr.type_ "button"
                , Attr.attribute "data-testid" "presentation-toggle"
                , Attr.attribute "aria-label"
                    (case model.language of
                        Fi ->
                            "Poistu esitystilasta"

                        En ->
                            "Leave presentation"
                    )
                , onClick ExitPresentation
                , Attr.style "background" "transparent"
                , Attr.style "border" "1px solid rgba(255, 255, 255, 0.2)"
                , Attr.style "color" "rgba(255, 255, 255, 0.6)"
                , Attr.style "min-width" "36px"
                , Attr.style "min-height" "36px"
                , Attr.style "cursor" "pointer"
                ]
                [ FeatherIcons.minimize |> FeatherIcons.withSize 18 |> FeatherIcons.toHtml [ Attr.attribute "aria-hidden" "true" ] ]
            ]
        , case spotlight of
            Just featured ->
                spotlightOverlay model c featured height

            Nothing ->
                if waiting then
                    presentationLobby model c (height - headerPx) shortUrl url

                else
                    div
                        [ Attr.attribute "data-testid" "presentation-grid"
                        , Attr.attribute "data-cols" (String.fromInt fit.cols)
                        , Attr.style "flex" "1"
                        , Attr.style "display" "grid"
                        , Attr.style "grid-template-columns" ("repeat(" ++ String.fromInt fit.cols ++ ", " ++ String.fromInt fit.cardWidth ++ "px)")
                        , Attr.style "gap" "8px"
                        , Attr.style "padding" (String.fromInt pad ++ "px")
                        , Attr.style "justify-content" "center"
                        , Attr.style "align-content" "start"
                        , Attr.style "overflow" "hidden"
                        ]
                        (List.map (competitionCard model c (Just fit.cardWidth)) seats)
        ]


{-| The spotlight over the turning 3D build: the build's label and bricks, and
a strip of every build with the featured one marked, plus pinned/auto-rotation.
-}
spotlightOverlay : Model -> Competition -> Competition.SeatView -> Int -> Html Msg
spotlightOverlay model c featured height =
    let
        labelPx =
            clamp 20 72 (height // 14)

        thumbPx =
            clamp 36 96 (height // 12)

        strip =
            CompetitionStage.eligible (Competition.sortedSeats c)
    in
    div
        [ Attr.attribute "data-testid" "competition-spotlight"
        , Attr.attribute "data-seat" (String.fromInt featured.seat)
        , Attr.style "position" "relative"
        , Attr.style "z-index" "1"
        , Attr.style "flex" "1"
        , Attr.style "display" "flex"
        , Attr.style "flex-direction" "column"
        , Attr.style "justify-content" "flex-end"
        , Attr.style "gap" "12px"
        , Attr.style "padding" "16px"
        , Attr.style "pointer-events" "none"
        , Attr.style "background" "linear-gradient(rgba(5, 19, 29, 0) 60%, rgba(5, 19, 29, 0.85))"
        ]
        [ div [ Attr.style "display" "flex", Attr.style "flex-direction" "column", Attr.style "gap" "4px" ]
            [ div
                [ Attr.attribute "data-testid" "spotlight-label"
                , Attr.style "font-size" (String.fromInt labelPx ++ "px")
                , Attr.style "font-weight" "800"
                , Attr.style "line-height" "1.1"
                , Attr.style "overflow-wrap" "anywhere"
                , Attr.style "text-shadow" "0 2px 8px rgba(0, 0, 0, 0.6)"
                ]
                [ text (Competition.seatLabel model.language c featured) ]
            , div
                [ Attr.style "font-size" (String.fromInt (max 14 (labelPx // 2)) ++ "px")
                , Attr.style "opacity" "0.8"
                ]
                [ text (bricksText model.language featured.bricks) ]
            ]
        , div [ Attr.style "display" "flex", Attr.style "align-items" "flex-end", Attr.style "gap" "12px" ]
            [ div
                [ Attr.attribute "data-testid" "spotlight-strip"
                , Attr.style "flex" "1"
                , Attr.style "display" "flex"
                , Attr.style "gap" "6px"
                , Attr.style "overflow" "hidden"
                ]
                (List.map
                    (\seat ->
                        let
                            current =
                                seat.seat == featured.seat
                        in
                        div
                            [ Attr.attribute "data-testid" "spotlight-strip-item"
                            , Attr.attribute "data-seat" (String.fromInt seat.seat)
                            , Attr.attribute "data-current"
                                (if current then
                                    "true"

                                 else
                                    "false"
                                )
                            , Attr.style "flex-shrink" "0"
                            , Attr.style "width" (String.fromInt (thumbPx * 4 // 3) ++ "px")
                            , Attr.style "height" (String.fromInt thumbPx ++ "px")
                            , Attr.style "border"
                                (if current then
                                    "3px solid #facc15"

                                 else
                                    "1px solid rgba(255, 255, 255, 0.25)"
                                )
                            , Attr.style "opacity"
                                (if current then
                                    "1"

                                 else
                                    "0.6"
                                )
                            , Attr.style "background" "rgba(255, 255, 255, 0.08)"
                            , Attr.style "box-sizing" "border-box"
                            ]
                            (if String.isEmpty seat.thumbnail then
                                []

                             else
                                [ Html.img
                                    [ Attr.src seat.thumbnail
                                    , Attr.alt ""
                                    , Attr.style "width" "100%"
                                    , Attr.style "height" "100%"
                                    , Attr.style "object-fit" "contain"
                                    ]
                                    []
                                ]
                            )
                    )
                    strip
                )
            , div
                [ Attr.attribute "data-testid" "spotlight-mode"
                , Attr.attribute "data-pinned"
                    (if c.stage.spotlight.seat /= Nothing then
                        "true"

                     else
                        "false"
                    )
                , Attr.style "display" "inline-flex"
                , Attr.style "align-items" "center"
                , Attr.style "gap" "6px"
                , Attr.style "font-size" (String.fromInt (max 14 (labelPx // 2)) ++ "px")
                , Attr.style "opacity" "0.8"
                , Attr.style "white-space" "nowrap"
                ]
                (case c.stage.spotlight.seat of
                    Just _ ->
                        [ FeatherIcons.mapPin |> FeatherIcons.withSize 18 |> FeatherIcons.toHtml [ Attr.attribute "aria-hidden" "true" ]
                        , text (pickText model.language "Kiinnitetty" "Pinned")
                        ]

                    Nothing ->
                        [ FeatherIcons.refreshCw |> FeatherIcons.withSize 18 |> FeatherIcons.toHtml [ Attr.attribute "aria-hidden" "true" ]
                        , text (String.fromInt (c.stage.spotlight.intervalMs // 1000) ++ " s")
                        ]
                )
            ]
        ]


pickText : Language -> String -> String -> String
pickText lang fi en =
    case lang of
        Fi ->
            fi

        En ->
            en


{-| The host's presentation remote: what the projector shows (grid or
spotlight), the spotlight's build (previous / next / pin / auto-rotation and its
interval) and the names toggle. Under 640 px it is a bottom sheet, so the host
steers from a phone while the projector follows on the spectator link.
-}
stageRemote : Model -> Competition -> Html Msg
stageRemote model c =
    let
        t =
            pickText model.language

        narrow =
            gridNarrow model

        stage =
            c.stage

        featured =
            Competition.featured model.nowMillis c |> Maybe.andThen (\seat -> Dict.get seat c.seats)

        pinned =
            stage.spotlight.seat /= Nothing

        hasBuilds =
            not (List.isEmpty (CompetitionStage.eligible (Competition.sortedSeats c)))

        section title children =
            div [ Attr.style "display" "flex", Attr.style "flex-direction" "column", Attr.style "gap" "6px" ]
                (div [ Attr.style "font-size" "12px", Attr.style "font-weight" "700", Attr.style "opacity" "0.7", Attr.style "text-transform" "uppercase", Attr.style "letter-spacing" "0.05em" ]
                    [ text title ]
                    :: children
                )

        row =
            div [ Attr.style "display" "flex", Attr.style "flex-wrap" "wrap", Attr.style "align-items" "center", Attr.style "gap" "6px" ]
    in
    div
        ([ Attr.attribute "data-testid" "stage-remote"
         , Attr.attribute "role" "region"
         , Attr.attribute "aria-label" (t "Ohjaa esitystä" "Presentation remote")
         , Attr.style "display" "flex"
         , Attr.style "flex-direction" "column"
         , Attr.style "gap" "12px"
         , Attr.style "padding" "12px 16px"
         , Attr.style "background" "color-mix(in srgb, var(--color-bg-dark) 92%, white)"
         , Attr.style "border-bottom" "1px solid rgba(255, 255, 255, 0.1)"
         ]
            ++ (if narrow then
                    [ Attr.style "position" "fixed"
                    , Attr.style "left" "0"
                    , Attr.style "right" "0"
                    , Attr.style "bottom" "0"
                    , Attr.style "z-index" "40"
                    , Attr.style "max-height" "70vh"
                    , Attr.style "overflow-y" "auto"
                    , Attr.style "border-top" "1px solid rgba(255, 255, 255, 0.2)"
                    , Attr.style "border-radius" "12px 12px 0 0"
                    , Attr.style "box-shadow" "0 -10px 25px rgba(0, 0, 0, 0.4)"
                    ]

                else
                    []
               )
        )
        [ div [ Attr.style "display" "flex", Attr.style "align-items" "center", Attr.style "gap" "8px" ]
            [ h2 [ Attr.style "flex" "1", Attr.style "margin" "0", Attr.style "font-size" "15px", Attr.style "font-weight" "700" ]
                [ text (t "Ohjaa esitystä" "Presentation remote") ]
            , button
                [ Attr.type_ "button"
                , Attr.attribute "data-testid" "stage-remote-close"
                , Attr.attribute "aria-label" (t "Sulje" "Close")
                , onClick ToggleRemote
                , Attr.style "display" "inline-flex"
                , Attr.style "align-items" "center"
                , Attr.style "justify-content" "center"
                , Attr.style "min-width" "40px"
                , Attr.style "min-height" "40px"
                , Attr.style "border-radius" "6px"
                , Attr.style "border" "1px solid rgba(255, 255, 255, 0.25)"
                , Attr.style "background" "rgba(255, 255, 255, 0.08)"
                , Attr.style "color" "var(--color-text-on-dark)"
                , Attr.style "cursor" "pointer"
                ]
                [ FeatherIcons.x |> FeatherIcons.withSize 18 |> FeatherIcons.toHtml [ Attr.attribute "aria-hidden" "true" ] ]
            ]
        , section (t "Näkymä" "View")
            [ row
                [ remoteChip "stage-view-grid" FeatherIcons.grid (t "Ruudukko" "Grid") (stage.view == CompetitionStage.GridView) (Just (SetStageView CompetitionStage.GridView))
                , remoteChip "stage-view-spotlight" FeatherIcons.monitor (t "Esittely" "Spotlight") (stage.view == CompetitionStage.SpotlightView) (Just (SetStageView CompetitionStage.SpotlightView))
                ]
            ]
        , section (t "Esittely" "Spotlight")
            [ span
                [ Attr.attribute "data-testid" "spotlight-current"
                , Attr.attribute "aria-live" "polite"
                , Attr.style "font-weight" "700"
                , Attr.style "overflow-wrap" "anywhere"
                ]
                [ text (Maybe.map (Competition.gridLabel model.language c) featured |> Maybe.withDefault "–") ]
            , row
                [ remoteChip "spotlight-prev" FeatherIcons.chevronLeft (t "Edellinen" "Previous") False (whenTrue hasBuilds (StepSpotlight -1))
                , remoteChip "spotlight-next" FeatherIcons.chevronRight (t "Seuraava" "Next") False (whenTrue hasBuilds (StepSpotlight 1))
                ]
            , row
                [ if pinned then
                    remoteChip "spotlight-pin" FeatherIcons.refreshCw (t "Vaihda automaattisesti" "Rotate automatically") False (Just (PinSpotlight Nothing))

                  else
                    remoteChip "spotlight-pin" FeatherIcons.mapPin (t "Kiinnitä" "Pin") False (Maybe.map (\seat -> PinSpotlight (Just seat.seat)) featured)
                ]
            , row
                (span [ Attr.style "font-size" "13px", Attr.style "opacity" "0.75" ] [ text (t "Vaihtoväli" "Interval") ]
                    :: List.map
                        (\ms ->
                            remoteChip ("spotlight-interval-" ++ String.fromInt ms)
                                FeatherIcons.clock
                                (String.fromInt (ms // 1000) ++ " s")
                                (stage.spotlight.intervalMs == ms)
                                (Just (SetSpotlightInterval ms))
                        )
                        CompetitionStage.intervals
                )
            ]
        , section (t "Nimet" "Names")
            [ button
                [ Attr.type_ "button"
                , Attr.attribute "data-testid" "names-toggle"
                , Attr.attribute "role" "switch"
                , Attr.attribute "aria-checked"
                    (if c.namesShown then
                        "true"

                     else
                        "false"
                    )
                , onClick (SetNamesShown (not c.namesShown))
                , Attr.style "display" "inline-flex"
                , Attr.style "align-items" "center"
                , Attr.style "gap" "8px"
                , Attr.style "align-self" "flex-start"
                , Attr.style "min-height" "40px"
                , Attr.style "padding" "6px 14px"
                , Attr.style "border-radius" "9999px"
                , Attr.style "border" "1px solid rgba(255, 255, 255, 0.25)"
                , Attr.style "background"
                    (if c.namesShown then
                        "#059669"

                     else
                        "rgba(255, 255, 255, 0.08)"
                    )
                , Attr.style "color" "var(--color-text-on-dark)"
                , Attr.style "font-size" "14px"
                , Attr.style "font-weight" "700"
                , Attr.style "cursor" "pointer"
                ]
                [ (if c.namesShown then
                    FeatherIcons.eye

                   else
                    FeatherIcons.eyeOff
                  )
                    |> FeatherIcons.withSize 16
                    |> FeatherIcons.toHtml [ Attr.attribute "aria-hidden" "true" ]
                , text (t "Näytä nimet muille" "Show names to everyone")
                ]
            , span [ Attr.attribute "data-testid" "names-hint", Attr.style "font-size" "13px", Attr.style "opacity" "0.75" ]
                [ text
                    (if c.namesShown then
                        t "Nimet näkyvät kaikille." "Names are visible to everyone."

                     else
                        t "Nimet on piilotettu: muut näkevät vain \"Rakennelma N\"." "Names are hidden: everyone else sees only \"Build N\"."
                    )
                ]
            ]
        ]


whenTrue : Bool -> Msg -> Maybe Msg
whenTrue condition msg =
    if condition then
        Just msg

    else
        Nothing


{-| A remote button: `pressed` marks the current choice, `Nothing` disables it.
Large enough to hit on a phone.
-}
remoteChip : String -> FeatherIcons.Icon -> String -> Bool -> Maybe Msg -> Html Msg
remoteChip testId icon label pressed maybeMsg =
    gridButtonWith
        [ Attr.attribute "aria-pressed"
            (if pressed then
                "true"

             else
                "false"
            )
        , Attr.style "min-height" "40px"
        , Attr.style "background"
            (if pressed then
                "#2563eb"

             else
                "rgba(255, 255, 255, 0.08)"
            )
        ]
        testId
        icon
        label
        maybeMsg


presentationQrBadge : Int -> String -> Html Msg
presentationQrBadge size url =
    case QRCode.fromString url of
        Ok qr ->
            div
                [ Attr.attribute "data-testid" "presentation-qr-badge"
                , Attr.style "width" (String.fromInt size ++ "px")
                , Attr.style "height" (String.fromInt size ++ "px")
                , Attr.style "background" "#ffffff"
                , Attr.style "padding" "4px"
                , Attr.style "box-sizing" "border-box"
                , Attr.style "flex-shrink" "0"
                ]
                [ QRCode.toSvg [ Svg.Attributes.width "100%", Svg.Attributes.height "100%" ] qr ]

        Err _ ->
            text ""


presentationLobby : Model -> Competition -> Int -> String -> String -> Html Msg
presentationLobby model c bodyHeight shortUrl url =
    let
        qrSize =
            clamp 160 720 (min (bodyHeight * 7 // 10) (model.windowWidth * 45 // 100))

        t fi en =
            case model.language of
                Fi ->
                    fi

                En ->
                    en
    in
    div
        [ Attr.attribute "data-testid" "presentation-lobby"
        , Attr.style "flex" "1"
        , Attr.style "display" "flex"
        , Attr.style "flex-wrap" "wrap"
        , Attr.style "align-items" "center"
        , Attr.style "justify-content" "center"
        , Attr.style "gap" "4vw"
        , Attr.style "padding" "16px"
        , Attr.style "overflow" "hidden"
        ]
        [ case QRCode.fromString url of
            Ok qr ->
                div
                    [ Attr.attribute "data-testid" "presentation-qr"
                    , Attr.style "width" (String.fromInt qrSize ++ "px")
                    , Attr.style "height" (String.fromInt qrSize ++ "px")
                    , Attr.style "background" "#ffffff"
                    , Attr.style "padding" "16px"
                    , Attr.style "box-sizing" "border-box"
                    ]
                    [ QRCode.toSvg [ Svg.Attributes.width "100%", Svg.Attributes.height "100%" ] qr ]

            Err _ ->
                text ""
        , div
            [ Attr.style "display" "flex"
            , Attr.style "flex-direction" "column"
            , Attr.style "gap" "16px"
            , Attr.style "max-width" "40vw"
            ]
            [ div [ Attr.style "font-size" "clamp(20px, 3.5vh, 48px)", Attr.style "font-weight" "700" ]
                [ text (t "Liity kisaan" "Join the competition") ]
            , div
                [ Attr.attribute "data-testid" "presentation-link"
                , Attr.style "font-size" "clamp(16px, 3vh, 40px)"
                , Attr.style "font-family" "monospace"
                , Attr.style "overflow-wrap" "anywhere"
                ]
                [ text shortUrl ]
            , div [ Attr.attribute "data-testid" "presentation-seats", Attr.style "font-size" "clamp(18px, 4vh, 56px)", Attr.style "font-weight" "800" ]
                [ text (competitionSeatsText c ++ t " paikkaa varattu" " seats taken") ]
            , div [ Attr.style "display" "flex", Attr.style "flex-wrap" "wrap", Attr.style "gap" "6px", Attr.style "max-height" "30vh", Attr.style "overflow" "hidden" ]
                (List.map
                    (\seat ->
                        span
                            [ Attr.style "padding" "4px 10px"
                            , Attr.style "border-radius" "9999px"
                            , Attr.style "background" "rgba(255, 255, 255, 0.12)"
                            , Attr.style "font-size" "clamp(12px, 2vh, 24px)"
                            ]
                            [ text (Competition.seatLabel model.language c seat) ]
                    )
                    (Competition.displaySeats c)
                )
            ]
        ]


competitionSeatsText : Competition -> String
competitionSeatsText c =
    let
        taken =
            Maybe.map .seatsTaken c.counts |> Maybe.withDefault (Dict.size c.seats)

        max =
            case ( c.counts, c.schedule ) of
                ( Just counts, _ ) ->
                    counts.maxParticipants

                ( Nothing, Just schedule ) ->
                    schedule.maxParticipants

                _ ->
                    0
    in
    String.fromInt taken ++ " / " ++ String.fromInt max


{-| A participant of a `set` competition: builds only with the kit around the
glued base.
-}
competitionSetParticipant : Model -> Bool
competitionSetParticipant model =
    case model.competition of
        Just c ->
            c.role == Competition.Participant && c.kind == Just BuildGame.Set

        Nothing ->
            False


{-| Edits a set competition does not allow, because the server would reject
the build (plan §4.2, §6.3): paste and duplicate can exceed the kit; grouping
makes a new submodel with a loose reference, or glues loose parts through a
glued group.
-}
blockedInSetCompetition : Msg -> Bool
blockedInSetCompetition msg =
    case msg of
        Paste ->
            True

        Duplicate ->
            True

        Group ->
            True

        Ungroup ->
            True

        ToggleGroupLock ->
            True

        StudioMsg Core.DuplicateSelection ->
            True

        StudioMsg Core.PasteClipboard ->
            True

        StudioMsg Core.GroupSelection ->
            True

        StudioMsg Core.ExplodeSelection ->
            True

        StudioMsg Core.ToggleGroupLock ->
            True

        StudioMsg (Core.SetColorSelection _) ->
            True

        _ ->
            False


{-| The safety net behind `blockedInSetCompetition`: in a set competition, an
edit that turns an acceptable build into one the server rejects (whatever path
made it, a keyboard shortcut inside the studio included) is undone, so a
participant never gets into a reject → resync loop.
-}
setCompetitionGuard : Msg -> Model -> Model -> ( Model, Cmd Msg )
setCompetitionGuard msg before after =
    if
        competitionSetParticipant before
            && not (isCompetitionMsg msg)
            && after.studio.document
            /= before.studio.document
            && setBuildAllowed before before.studio.document
            && not (setBuildAllowed before after.studio.document)
    then
        let
            ( resetStudio, studioCmd, _ ) =
                Core.resetDocument before.studio.document after.studio

            ( toasted, toastCmd ) =
                showToast
                    (case before.language of
                        Fi ->
                            "Kisassa rakennetaan vain annetuilla osilla"

                        En ->
                            "In this competition you build with the given parts only"
                    )
                    { after | studio = resetStudio, inventory = before.inventory, ringPart = Nothing }
        in
        ( toasted, Cmd.batch [ Cmd.map StudioMsg studioCmd, toastCmd ] )

    else
        ( after, Cmd.none )


{-| Whether a board would pass the server's set-competition checks against
the board before it: same submodels, the glued base untouched, no loose submodel
reference, and loose parts within the kit.
-}
setBuildAllowed : Model -> Document.Document -> Bool
setBuildAllowed model doc =
    let
        before =
            model.studio.document

        names d =
            List.map (.name >> Document.normalise) d.submodels |> List.sort

        glued d =
            Document.gluedIds d

        gluedSignature d =
            Document.placements d
                |> List.filter (\p -> Set.member p.id (glued d))
                |> List.map
                    (\p ->
                        let
                            r =
                                Mat4.toRecord p.matrix
                        in
                        String.join ","
                            (String.toLower p.part
                                :: String.fromInt p.color
                                :: List.map String.fromFloat [ r.m11, r.m12, r.m13, r.m14, r.m21, r.m22, r.m23, r.m24, r.m31, r.m32, r.m33, r.m34 ]
                            )
                    )
                |> List.sort

        looseLeaves =
            Document.placements doc
                |> List.filter (\p -> not (Set.member p.id (glued doc)))

        looseReference =
            List.any (\p -> Document.isSubmodelReference p doc) looseLeaves

        kitKey part color =
            String.toLower part ++ ":" ++ String.fromInt color

        allowed =
            List.foldl (\item acc -> Dict.update (kitKey item.part item.color) (Maybe.withDefault 0 >> (+) item.count >> Just) acc) Dict.empty model.inventory

        used =
            List.foldl (\p acc -> Dict.update (kitKey p.part p.color) (Maybe.withDefault 0 >> (+) 1 >> Just) acc) Dict.empty looseLeaves
    in
    (names doc == names before)
        && (gluedSignature doc == gluedSignature before)
        && not looseReference
        && List.all (\( key, n ) -> n <= Maybe.withDefault 0 (Dict.get key allowed)) (Dict.toList used)


{-| A subtle saved / saving mark beside the countdown: the server confirmed the
last build (`accepted`), or a change is still on its way.
-}
competitionSaveState : Model -> Competition -> BuildGame.Phase -> Html Msg
competitionSaveState model c phase =
    case ( c.status, phase ) of
        ( Competition.Seated, BuildGame.Waiting _ ) ->
            text ""

        ( Competition.Seated, _ ) ->
            span
                [ Attr.attribute "data-testid" "save-state"
                , Attr.attribute "data-saved"
                    (if c.saved then
                        "true"

                     else
                        "false"
                    )
                , Attr.style "font-weight" "500"
                , Attr.style "font-size" "11px"
                , Attr.style "opacity" "0.8"
                , Attr.style "padding-left" "6px"
                , Attr.style "border-left" "1px solid rgba(255, 255, 255, 0.4)"
                ]
                [ text
                    (case ( model.language, c.saved ) of
                        ( Fi, True ) ->
                            "Tallennettu"

                        ( Fi, False ) ->
                            "Tallennetaan…"

                        ( En, True ) ->
                            "Saved"

                        ( En, False ) ->
                            "Saving…"
                    )
                ]

        _ ->
            text ""
