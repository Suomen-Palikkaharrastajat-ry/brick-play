module LoadBuildTest exposing (suite)

{-| Tests for Brick Play's main-menu build loading dialog and the invariant that
loading is completely disabled in competition mode and read-only board modes.
-}

import Base64
import Expect
import Flate
import Game.BuildLoad as BuildLoad
import Game.QrShare as QrShare
import Html.Attributes as Attr
import Json.Encode as Encode
import LDraw.Document as Document
import Main exposing (Flags, Model, Msg(..), init, update, view)
import Studio.Core as Core
import Studio.HashPayload as HashPayload
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


startAt : Int
startAt =
    1766150400000


endAt : Int
endAt =
    startAt + 15 * 60000


flags : String -> Maybe { roomId : String, role : String } -> Flags
flags hash competition =
    { ldrawBase = "/ldraw"
    , ldrawFallbackBase = ""
    , initialHash = hash
    , initialBytes = Nothing
    , supportsPointerEvents = True
    , hintSeen = False
    , coarsePointer = False
    , language = Just "en"
    , testApiEnabled = False
    , baseUrl = Just "https://rakenna.palikkaharrastajat.fi/"
    , playerName = Just "Aino"
    , reducedMotion = False
    , competition = competition
    }


sampleLdr : String
sampleLdr =
    """0 Name: Sample Brick
1 4 0 0 0 1 0 0 0 1 0 0 0 1 3001.dat
"""


sampleDoc : Document.Document
sampleDoc =
    Document.parse sampleLdr


freeHash : String
freeHash =
    BuildLoad.encodeDocumentLink sampleDoc


encodePayload : HashPayload.Payload -> String
encodePayload payload =
    HashPayload.encode payload
        |> Flate.deflate
        |> Base64.fromBytes
        |> Maybe.map (HashPayload.standardToBase64Url >> (++) "#b/")
        |> Maybe.withDefault ""


puzzleHash : String
puzzleHash =
    encodePayload
        { mode = HashPayload.Puzzle
        , document = sampleDoc
        , kit = Just [ { part = "3005.dat", color = 14, count = 3 } ]
        }


fixedHash : String
fixedHash =
    encodePayload
        { mode = HashPayload.Puzzle
        , document = sampleDoc
        , kit = Nothing
        }


freeModel : Model
freeModel =
    init (flags "" Nothing) |> Tuple.first


settingsJson : Encode.Value
settingsJson =
    Encode.object
        [ ( "maxParticipants", Encode.int 2 )
        , ( "startAt", Encode.int startAt )
        , ( "endAt", Encode.int endAt )
        , ( "buildMinutes", Encode.int 15 )
        ]


competitionEvent : List ( String, Encode.Value ) -> Model -> Model
competitionEvent fields model =
    Tuple.first (update (CompetitionEvent (Encode.object fields)) model)


activeParticipant : Model
activeParticipant =
    init (flags "#/game/K7P2X4Q" (Just { roomId = "K7P2X4Q", role = "participant" }))
        |> Tuple.first
        |> competitionEvent
            [ ( "type", Encode.string "welcome" )
            , ( "roomId", Encode.string "K7P2X4Q" )
            , ( "now", Encode.int (startAt + 60000) )
            , ( "kind", Encode.string "free" )
            , ( "settings", settingsJson )
            , ( "seatsTaken", Encode.int 0 )
            , ( "starterBytes", Encode.list Encode.int [] )
            ]
        |> competitionEvent
            [ ( "type", Encode.string "joined" )
            , ( "seat", Encode.int 1 )
            , ( "name", Encode.string "Aino" )
            , ( "resumed", Encode.bool False )
            , ( "now", Encode.int (startAt + 60000) )
            , ( "settings", settingsJson )
            , ( "bricks", Encode.int 0 )
            ]


lockedParticipant : Model
lockedParticipant =
    init (flags "#/game/K7P2X4Q" (Just { roomId = "K7P2X4Q", role = "participant" }))
        |> Tuple.first
        |> competitionEvent
            [ ( "type", Encode.string "welcome" )
            , ( "roomId", Encode.string "K7P2X4Q" )
            , ( "now", Encode.int (startAt - 60000) )
            , ( "kind", Encode.string "free" )
            , ( "settings", settingsJson )
            , ( "seatsTaken", Encode.int 0 )
            , ( "starterBytes", Encode.list Encode.int [] )
            ]


spectatorModel : Model
spectatorModel =
    init (flags "#/game/K7P2X4Q" (Just { roomId = "K7P2X4Q", role = "spectator" }))
        |> Tuple.first


hostModel : Model
hostModel =
    init (flags "#/game/K7P2X4Q" (Just { roomId = "K7P2X4Q", role = "host" }))
        |> Tuple.first


viewerModel : Model
viewerModel =
    init (flags "#/watch/ROOM12" Nothing) |> Tuple.first


reverseHostModel : Model
reverseHostModel =
    init (flags "#/grid/ROOM12" Nothing) |> Tuple.first


testId : String -> Selector.Selector
testId id =
    Selector.attribute (Attr.attribute "data-testid" id)


placementCount : Model -> Int
placementCount model =
    List.length (Core.getPlacements model.studio)


suite : Test
suite =
    describe "Brick Play build loading"
        [ describe "free building menu and modal"
            [ test "hamburger menu includes Load... in free mode" <|
                \_ ->
                    let
                        menuOpened =
                            update ToggleMenu freeModel |> Tuple.first
                    in
                    view menuOpened
                        |> Query.fromHtml
                        |> Query.has [ Selector.text "Load..." ]
            , test "OpenLoadModal renders paste, clipboard, QR, and file controls" <|
                \_ ->
                    let
                        opened =
                            update OpenLoadModal freeModel |> Tuple.first
                    in
                    view opened
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.has [ testId "load-build-dialog" ]
                            , Query.has [ testId "paste-input" ]
                            , Query.has [ testId "paste-submit" ]
                            , Query.has [ testId "paste-clipboard" ]
                            , Query.has [ testId "scan-qr" ]
                            , Query.has [ testId "upload-ldraw" ]
                            ]
            , test "CloseLoadModal dismisses the dialog" <|
                \_ ->
                    let
                        closed =
                            freeModel
                                |> update OpenLoadModal
                                |> Tuple.first
                                |> update CloseLoadModal
                                |> Tuple.first
                    in
                    Expect.equal Nothing closed.loadModal
            , test "SubmitLoadPaste loads free #b/... link and closes modal" <|
                \_ ->
                    let
                        loaded =
                            freeModel
                                |> update OpenLoadModal
                                |> Tuple.first
                                |> update (LoadPasteChanged freeHash)
                                |> Tuple.first
                                |> update SubmitLoadPaste
                                |> Tuple.first
                    in
                    Expect.all
                        [ \m -> Expect.equal 1 (placementCount m)
                        , \m -> Expect.equal True m.free
                        , \m -> Expect.equal Nothing m.loadModal
                        ]
                        loaded
            , test "SubmitLoadPaste loads puzzle #b/... link with counted kit" <|
                \_ ->
                    let
                        loaded =
                            freeModel
                                |> update OpenLoadModal
                                |> Tuple.first
                                |> update (LoadPasteChanged puzzleHash)
                                |> Tuple.first
                                |> update SubmitLoadPaste
                                |> Tuple.first
                    in
                    Expect.all
                        [ \m -> Expect.equal 1 (placementCount m)
                        , \m -> Expect.equal False m.free
                        , \m -> Expect.equal 1 (List.length m.inventory)
                        ]
                        loaded
            , test "SubmitLoadPaste loads fixed model with parts glued" <|
                \_ ->
                    let
                        loaded =
                            freeModel
                                |> update OpenLoadModal
                                |> Tuple.first
                                |> update (LoadPasteChanged fixedHash)
                                |> Tuple.first
                                |> update SubmitLoadPaste
                                |> Tuple.first

                        allGlued =
                            Document.placements loaded.studio.document
                                |> List.all (\p -> Document.isGlued p.id loaded.studio.document)
                    in
                    Expect.all
                        [ \m -> Expect.equal 1 (placementCount m)
                        , \m -> Expect.equal False m.free
                        , \m -> Expect.equal [] m.inventory
                        , \_ -> Expect.equal True allGlued
                        ]
                        loaded
            , test "LoadClipboardReceived loads #/play/:room/b/... link" <|
                \_ ->
                    let
                        roomLink =
                            "https://rakenna.palikkaharrastajat.fi/#/play/ROOM99/" ++ String.dropLeft 1 freeHash

                        loaded =
                            update (LoadClipboardReceived roomLink) freeModel |> Tuple.first
                    in
                    Expect.equal 1 (placementCount loaded)
            , test "LoadClipboardReceived loads #model=...&parts=... link" <|
                \_ ->
                    let
                        textHash =
                            "#model=1%204%200%200%200%201%200%200%200%201%200%200%200%201%203001.dat&parts=3005:14:2"

                        loaded =
                            update (LoadClipboardReceived textHash) freeModel |> Tuple.first
                    in
                    Expect.all
                        [ \m -> Expect.equal 1 (placementCount m)
                        , \m -> Expect.equal 1 (List.length m.inventory)
                        ]
                        loaded
            , test "LoadQrScanned accepts cross-app build links and rejects viewer/grid/game/room" <|
                \_ ->
                    let
                        validQr =
                            "https://pienajot.palikkaharrastajat.fi/" ++ freeHash

                        loaded =
                            update (LoadQrScanned validQr) freeModel |> Tuple.first

                        rejected =
                            update OpenLoadModal freeModel
                                |> Tuple.first
                                |> update (LoadQrScanned "https://rakenna.palikkaharrastajat.fi/#/game/ROOM12")
                                |> Tuple.first
                    in
                    Expect.all
                        [ \_ -> Expect.equal 1 (placementCount loaded)
                        , \_ -> Expect.notEqual Nothing (Maybe.andThen .pasteError rejected.loadModal)
                        , \_ -> Expect.equal (Err QrShare.PlayLink) (QrShare.parseScannedForPlay "https://rakenna.palikkaharrastajat.fi/#/watch/ROOM12")
                        , \_ -> Expect.equal (Err QrShare.PlayLink) (QrShare.parseScannedForPlay "https://rakenna.palikkaharrastajat.fi/#/grid/ROOM12")
                        , \_ -> Expect.equal (Err QrShare.PlayLink) (QrShare.parseScannedForPlay "https://rakenna.palikkaharrastajat.fi/#/game/ROOM12")
                        , \_ -> Expect.equal (Err QrShare.RoomLink) (QrShare.parseScannedForPlay "https://rakenna.palikkaharrastajat.fi/#room=ABC")
                        ]
                        ()
            , test "LoadFileReceived loads raw LDraw text" <|
                \_ ->
                    let
                        loaded =
                            update (LoadFileReceived sampleLdr) freeModel |> Tuple.first
                    in
                    Expect.equal 1 (placementCount loaded)
            ]
        , describe "strictly disabled in competition mode and read-only boards"
            [ blockedSuite "active competition participant" activeParticipant
            , blockedSuite "locked competition participant" lockedParticipant
            , blockedSuite "competition spectator" spectatorModel
            , blockedSuite "competition host" hostModel
            , blockedSuite "live viewer" viewerModel
            , blockedSuite "reverse host" reverseHostModel
            ]
        ]


blockedSuite : String -> Model -> Test
blockedSuite label base =
    let
        initialCount =
            placementCount base
    in
    describe label
        [ test "omits Load... from hamburger menu" <|
            \_ ->
                let
                    menuOpened =
                        update ToggleMenu base |> Tuple.first
                in
                view menuOpened
                    |> Query.fromHtml
                    |> Query.hasNot [ Selector.text "Load..." ]
        , test "refuses OpenLoadModal and never renders dialog" <|
            \_ ->
                let
                    attempted =
                        update OpenLoadModal base |> Tuple.first
                in
                Expect.all
                    [ \m -> Expect.equal Nothing m.loadModal
                    , \m ->
                        view m
                            |> Query.fromHtml
                            |> Query.hasNot [ testId "load-build-dialog" ]
                    ]
                    attempted
        , test "blocks paste, clipboard, QR, and file loading messages" <|
            \_ ->
                let
                    afterAll =
                        base
                            |> update (LoadPasteChanged freeHash)
                            |> Tuple.first
                            |> update SubmitLoadPaste
                            |> Tuple.first
                            |> update (LoadClipboardReceived freeHash)
                            |> Tuple.first
                            |> update (LoadQrScanned ("https://rakenna.palikkaharrastajat.fi/" ++ freeHash))
                            |> Tuple.first
                            |> update (LoadFileReceived sampleLdr)
                            |> Tuple.first
                in
                Expect.all
                    [ \m -> Expect.equal initialCount (placementCount m)
                    , \m -> Expect.equal Nothing m.loadModal
                    ]
                    afterAll
        ]
