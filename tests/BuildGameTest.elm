module BuildGameTest exposing (suite)

{-| Tests for competition mode's pure parts (`BuildGame`: routes, schedule,
server messages, names, the presentation grid) and the share dialog's
Competition panel (`ShareModal`).
-}

import BuildGame exposing (Phase(..))
import CompetitionStage
import Expect
import Html
import Html.Attributes
import I18n exposing (Language(..))
import Json.Decode as Decode
import Json.Encode as Encode
import LDraw.Document as Document
import Link
import Math.Matrix4 as Mat4
import Math.Vector3 exposing (vec3)
import Set
import ShareModal exposing (ShareKind(..))
import Studio.HashPayload
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector
import Time


suite : Test
suite =
    describe "Competition"
        [ routeTests
        , scheduleTests
        , clockTests
        , eventTests
        , nameTests
        , fitGridTests
        , shareModalTests
        ]


routeTests : Test
routeTests =
    describe "parseRoute"
        [ test "a participant link, with or without an ignored payload" <|
            \_ ->
                Expect.equal
                    [ Just { room = "K7P2X4Q", role = BuildGame.Participant }
                    , Just { room = "K7P2X4Q", role = BuildGame.Participant }
                    , Just { room = "K7P2X4Q", role = BuildGame.Participant }
                    ]
                    (List.map BuildGame.parseRoute
                        [ "#/game/K7P2X4Q"
                        , "https://x.fi/#/game/k7p2x4q/b/QkYBAA"
                        , "#/game/K7P2X4Q/20.1766150400.15/b/abc"
                        ]
                    )
        , test "watch and host links" <|
            \_ ->
                Expect.equal
                    [ Just { room = "K7P2X4Q", role = BuildGame.Spectator }
                    , Just { room = "K7P2X4Q", role = BuildGame.Spectator }
                    , Just { room = "K7P2X4Q", role = BuildGame.Host }
                    , Just { room = "K7P2X4Q", role = BuildGame.Host }
                    , Just { room = "K7P2X4Q", role = BuildGame.Host }
                    ]
                    (List.map BuildGame.parseRoute
                        [ "#/game/K7P2X4Q/watch"
                        , "#/game/K7P2X4Q/watch/abcdefghijklmnopqrstuvwxyz_-0123"
                        , "#/game/K7P2X4Q/host/abcdefghijklmnopqrstuvwxyz_-0123"
                        , "#/game/K7P2X4Q/host"
                        , "#/game/K7P2X4Q/host/short"
                        ]
                    )
        , test "bad room ids and other routes are not competitions" <|
            \_ ->
                Expect.equal [ Nothing, Nothing, Nothing, Nothing, Nothing, Nothing ]
                    (List.map BuildGame.parseRoute
                        [ "#/game/ABC"
                        , "#/game/ABCDEFGHIJKLMNOPQ"
                        , "#/game/AB-CD"
                        , "#/play/K7P2X4Q/b/abc"
                        , "#/grid/K7P2X4Q"
                        , ""
                        ]
                    )
        ]


schedule : BuildGame.Schedule
schedule =
    { maxParticipants = 8, startAt = 1766150400000, endAt = 1766150400000 + 15 * 60000, buildMinutes = 15 }


scheduleTests : Test
scheduleTests =
    describe "schedule"
        [ test "phaseOf runs waiting, building, finished" <|
            \_ ->
                Expect.equal
                    [ Waiting 1000, Building (15 * 60000), Building 1, Finished ]
                    (List.map (\t -> BuildGame.phaseOf t schedule)
                        [ schedule.startAt - 1000, schedule.startAt, schedule.endAt - 1, schedule.endAt ]
                    )
        , test "the server clock offset decides, whatever the device clock says" <|
            \_ ->
                let
                    deviceNow =
                        schedule.startAt - 10 * 60000

                    offset =
                        10 * 60000 + 5000
                in
                Expect.equal (Building (schedule.endAt - schedule.startAt - 5000)) (BuildGame.phaseOf (deviceNow + offset) schedule)
        , test "the seat limit is 1–50 and building time 1–120" <|
            \_ ->
                Expect.equal [ 1, 50, 50, 1, 120 ]
                    [ BuildGame.clampMaxParticipants 0
                    , BuildGame.clampMaxParticipants 50
                    , BuildGame.clampMaxParticipants 51
                    , BuildGame.clampBuildMinutes 0
                    , BuildGame.clampBuildMinutes 121
                    ]
        , test "formatCountdown rounds partial seconds up" <|
            \_ ->
                Expect.equal [ "0:00", "0:01", "1:01", "1:00:00" ]
                    (List.map BuildGame.formatCountdown [ 0, 1, 61000, 3600000 ])
        ]


{-| 2025-12-19 10:00:30 UTC.
-}
tenAm : Int
tenAm =
    1766138400000 + 30000


clockTests : Test
clockTests =
    describe "start time"
        [ test "a later clock time is today" <|
            \_ -> Expect.equal (tenAm - 30000 + 30 * 60000) (BuildGame.startAtFromClock Time.utc tenAm "10:30")
        , test "an earlier clock time is tomorrow" <|
            \_ -> Expect.equal (tenAm - 30000 - 3600000 + 24 * 3600000) (BuildGame.startAtFromClock Time.utc tenAm "09:00")
        , test "an empty time means now" <|
            \_ -> Expect.equal tenAm (BuildGame.startAtFromClock Time.utc tenAm "")
        , test "clockText shows local HH:MM" <|
            \_ -> Expect.equal "10:00" (BuildGame.clockText Time.utc tenAm)
        ]


settingsJson : Encode.Value
settingsJson =
    Encode.object
        [ ( "maxParticipants", Encode.int 8 )
        , ( "startAt", Encode.int schedule.startAt )
        , ( "endAt", Encode.int schedule.endAt )
        , ( "buildMinutes", Encode.int 15 )
        ]


decodeEvent : List ( String, Encode.Value ) -> Result Decode.Error BuildGame.Event
decodeEvent fields =
    Decode.decodeValue BuildGame.eventDecoder (Encode.object fields)


stage2 : CompetitionStage.Stage
stage2 =
    { v = 3, view = CompetitionStage.SpotlightView, spotlight = { seat = Nothing, since = 1000, intervalMs = 8000 } }


stageFields : List ( String, Encode.Value )
stageFields =
    [ ( "v", Encode.int 3 )
    , ( "view", Encode.string "spotlight" )
    , ( "spotlight", Encode.object [ ( "seat", Encode.null ), ( "since", Encode.int 1000 ), ( "intervalMs", Encode.int 8000 ) ] )
    ]


stageJson : Encode.Value
stageJson =
    Encode.object stageFields


withNames : Bool -> Encode.Value
withNames shown =
    Encode.object
        [ ( "maxParticipants", Encode.int 8 )
        , ( "startAt", Encode.int 1766150400000 )
        , ( "endAt", Encode.int (1766150400000 + 15 * 60000) )
        , ( "buildMinutes", Encode.int 15 )
        , ( "namesShown", Encode.bool shown )
        ]


eventTests : Test
eventTests =
    describe "eventDecoder"
        [ test "welcome" <|
            \_ ->
                decodeEvent
                    [ ( "type", Encode.string "welcome" )
                    , ( "roomId", Encode.string "K7P2X4Q" )
                    , ( "now", Encode.int 5 )
                    , ( "kind", Encode.string "set" )
                    , ( "settings", settingsJson )
                    , ( "seatsTaken", Encode.int 3 )
                    , ( "starterBytes", Encode.list Encode.int [ 66, 70, 1, 0 ] )
                    ]
                    |> Expect.equal
                        (Ok
                            (BuildGame.WelcomeEvent
                                { roomId = "K7P2X4Q", now = 5, kind = BuildGame.Set, schedule = schedule, seatsTaken = 3, starterBytes = [ 66, 70, 1, 0 ], stage = Nothing, namesShown = Nothing }
                            )
                        )
        , test "joined with and without a model" <|
            \_ ->
                [ decodeEvent
                    [ ( "type", Encode.string "joined" )
                    , ( "seat", Encode.int 2 )
                    , ( "name", Encode.string "Aino" )
                    , ( "resumed", Encode.bool True )
                    , ( "now", Encode.int 9 )
                    , ( "settings", settingsJson )
                    , ( "bytes", Encode.list Encode.int [ 1 ] )
                    , ( "bricks", Encode.int 4 )
                    , ( "modelAt", Encode.int 7 )
                    ]
                , decodeEvent
                    [ ( "type", Encode.string "joined" )
                    , ( "seat", Encode.int 2 )
                    , ( "name", Encode.string "Aino" )
                    , ( "resumed", Encode.bool False )
                    , ( "now", Encode.int 9 )
                    , ( "settings", settingsJson )
                    , ( "bricks", Encode.int 0 )
                    ]
                ]
                    |> Expect.equal
                        [ Ok (BuildGame.JoinedEvent { seat = 2, name = "Aino", resumed = True, now = 9, schedule = schedule, bytes = Just [ 1 ], bricks = 4, modelAt = Just 7 })
                        , Ok (BuildGame.JoinedEvent { seat = 2, name = "Aino", resumed = False, now = 9, schedule = schedule, bytes = Nothing, bricks = 0, modelAt = Nothing })
                        ]
        , test "resync, settings, seat_removed, counts, host_ok" <|
            \_ ->
                [ decodeEvent [ ( "type", Encode.string "resync" ), ( "bytes", Encode.list Encode.int [ 1, 2 ] ) ]
                , decodeEvent [ ( "type", Encode.string "settings" ), ( "now", Encode.int 3 ), ( "settings", settingsJson ) ]
                , decodeEvent [ ( "type", Encode.string "seat_removed" ), ( "seat", Encode.int 4 ) ]
                , decodeEvent
                    [ ( "type", Encode.string "counts" )
                    , ( "seatsTaken", Encode.int 3 )
                    , ( "maxParticipants", Encode.int 8 )
                    , ( "online", Encode.int 2 )
                    , ( "spectators", Encode.int 5 )
                    ]
                , decodeEvent [ ( "type", Encode.string "host_ok" ) ]
                ]
                    |> Expect.equal
                        [ Ok (BuildGame.Resync { bytes = [ 1, 2 ], modelAt = Nothing })
                        , Ok (BuildGame.SettingsChanged { now = 3, schedule = schedule, namesShown = Nothing })
                        , Ok (BuildGame.SeatRemoved 4)
                        , Ok (BuildGame.CountsEvent { seatsTaken = 3, maxParticipants = 8, online = 2, spectators = 5 })
                        , Ok BuildGame.HostOk
                        ]
        , test "a partial seat leaves the build and thumbnail out" <|
            \_ ->
                decodeEvent
                    [ ( "type", Encode.string "seat" )
                    , ( "seat", Encode.int 1 )
                    , ( "name", Encode.string "Aino" )
                    , ( "online", Encode.bool False )
                    , ( "bricks", Encode.int 3 )
                    ]
                    |> Expect.equal
                        (Ok (BuildGame.Seat { seat = 1, name = Just "Aino", anon = Nothing, online = False, bricks = 3, modelAt = Nothing, bytes = Nothing, thumbAt = Nothing, thumb = Nothing }))
        , test "a full seat" <|
            \_ ->
                decodeEvent
                    [ ( "type", Encode.string "seat" )
                    , ( "seat", Encode.int 1 )
                    , ( "name", Encode.string "Aino" )
                    , ( "online", Encode.bool True )
                    , ( "bricks", Encode.int 3 )
                    , ( "modelAt", Encode.int 10 )
                    , ( "bytes", Encode.list Encode.int [ 9 ] )
                    , ( "thumbAt", Encode.int 11 )
                    , ( "thumb", Encode.string "data:image/webp;base64,AA" )
                    ]
                    |> Expect.equal
                        (Ok (BuildGame.Seat { seat = 1, name = Just "Aino", anon = Nothing, online = True, bricks = 3, modelAt = Just 10, bytes = Just [ 9 ], thumbAt = Just 11, thumb = Just "data:image/webp;base64,AA" }))
        , test "errors, status and the create results" <|
            \_ ->
                [ decodeEvent [ ( "type", Encode.string "error" ), ( "code", Encode.string "rejected_build" ), ( "reason", Encode.string "kit_exceeded" ), ( "detail", Encode.object [] ) ]
                , decodeEvent [ ( "type", Encode.string "error" ), ( "code", Encode.string "throttled" ), ( "retryInMs", Encode.int 1200 ) ]
                , decodeEvent [ ( "type", Encode.string "error" ), ( "code", Encode.string "not_started" ), ( "seq", Encode.int 3 ), ( "frame", Encode.string "model" ), ( "retryInMs", Encode.int 1500 ) ]
                , decodeEvent [ ( "type", Encode.string "status" ), ( "state", Encode.string "open" ) ]
                , decodeEvent [ ( "type", Encode.string "created" ), ( "roomId", Encode.string "K7P2X4Q" ), ( "hostKey", Encode.string "key" ) ]
                , decodeEvent [ ( "type", Encode.string "createFailed" ), ( "error", Encode.string "totp_required" ) ]
                ]
                    |> Expect.equal
                        [ Ok (BuildGame.ErrorEvent { code = "rejected_build", reason = Just "kit_exceeded", retryInMs = Nothing })
                        , Ok (BuildGame.ErrorEvent { code = "throttled", reason = Nothing, retryInMs = Just 1200 })
                        , Ok (BuildGame.ErrorEvent { code = "not_started", reason = Nothing, retryInMs = Just 1500 })
                        , Ok (BuildGame.Status "open")
                        , Ok (BuildGame.Created { roomId = "K7P2X4Q", hostKey = "key" })
                        , Ok (BuildGame.CreateFailed "totp_required")
                        ]
        , test "accepted, saveState and namePrompt" <|
            \_ ->
                [ decodeEvent [ ( "type", Encode.string "accepted" ), ( "seq", Encode.int 4 ), ( "modelAt", Encode.int 12 ), ( "bricks", Encode.int 7 ), ( "saved", Encode.bool False ) ]
                , decodeEvent [ ( "type", Encode.string "accepted" ), ( "modelAt", Encode.int 12 ), ( "bricks", Encode.int 7 ) ]
                , decodeEvent [ ( "type", Encode.string "saveState" ), ( "saved", Encode.bool False ) ]
                , decodeEvent [ ( "type", Encode.string "namePrompt" ), ( "name", Encode.string "Aino" ) ]
                ]
                    |> Expect.equal
                        [ Ok (BuildGame.Accepted { modelAt = Just 12, bricks = 7, saved = False })
                        , Ok (BuildGame.Accepted { modelAt = Just 12, bricks = 7, saved = True })
                        , Ok (BuildGame.SaveState False)
                        , Ok (BuildGame.NamePrompt "Aino")
                        ]
        , test "stage 2: welcome with a stage and settings.namesShown" <|
            \_ ->
                decodeEvent
                    [ ( "type", Encode.string "welcome" )
                    , ( "roomId", Encode.string "K7P2X4Q" )
                    , ( "now", Encode.int 5 )
                    , ( "kind", Encode.string "free" )
                    , ( "settings", withNames False )
                    , ( "stage", stageJson )
                    ]
                    |> Result.map
                        (\event ->
                            case event of
                                BuildGame.WelcomeEvent w ->
                                    Just ( w.stage, w.namesShown )

                                _ ->
                                    Nothing
                        )
                    |> Expect.equal (Ok (Just ( Just stage2, Just False )))
        , test "stage 2: a stage frame and the names toggle in settings" <|
            \_ ->
                [ decodeEvent (( "type", Encode.string "stage" ) :: stageFields)
                , decodeEvent [ ( "type", Encode.string "settings" ), ( "now", Encode.int 3 ), ( "settings", withNames True ) ]
                ]
                    |> Expect.equal
                        [ Ok (BuildGame.StageEvent { stage = stage2, namesShown = Nothing })
                        , Ok (BuildGame.SettingsChanged { now = 3, schedule = schedule, namesShown = Just True })
                        ]
        , test "stage 2: names frames, shown with the list and hidden without" <|
            \_ ->
                [ decodeEvent
                    [ ( "type", Encode.string "names" )
                    , ( "shown", Encode.bool True )
                    , ( "names", Encode.list identity [ Encode.object [ ( "seat", Encode.int 2 ), ( "name", Encode.string "Aino" ) ] ] )
                    ]
                , decodeEvent [ ( "type", Encode.string "names" ), ( "shown", Encode.bool False ), ( "names", Encode.list identity [] ) ]
                ]
                    |> Expect.equal
                        [ Ok (BuildGame.NamesEvent { shown = Just True, names = [ { seat = 2, name = "Aino" } ] })
                        , Ok (BuildGame.NamesEvent { shown = Just False, names = [] })
                        ]
        , test "stage 2: a seat without a name carries its display number" <|
            \_ ->
                decodeEvent
                    [ ( "type", Encode.string "seat" )
                    , ( "seat", Encode.int 1 )
                    , ( "anon", Encode.int 7 )
                    , ( "online", Encode.bool True )
                    , ( "bricks", Encode.int 3 )
                    ]
                    |> Expect.equal
                        (Ok (BuildGame.Seat { seat = 1, name = Nothing, anon = Just 7, online = True, bricks = 3, modelAt = Nothing, bytes = Nothing, thumbAt = Nothing, thumb = Nothing }))
        , test "an unknown type is tolerated" <|
            \_ ->
                decodeEvent [ ( "type", Encode.string "something_new" ), ( "x", Encode.int 1 ) ]
                    |> Expect.equal (Ok (BuildGame.Unknown "something_new"))
        ]


nameTests : Test
nameTests =
    describe "sanitizeName"
        [ test "trims, drops control characters, keeps 1–24 characters" <|
            \_ ->
                Expect.equal
                    [ Just "Aino", Nothing, Nothing, Just "AinoVeeti", Just (String.repeat 24 "x") ]
                    (List.map BuildGame.sanitizeName
                        [ "  Aino ", "", "   \t ", "Aino\u{0000}\u{0007}Veeti", String.repeat 30 "x" ]
                    )
        , test "never splits a character outside the basic plane" <|
            \_ ->
                Expect.equal (Just (String.repeat 12 "🧱"))
                    (BuildGame.sanitizeName (String.repeat 13 "🧱"))
        ]


fitGridTests : Test
fitGridTests =
    let
        fits screen count =
            let
                fit =
                    BuildGame.fitGrid { count = count, width = screen.width, height = screen.height, aspect = 4 / 3, labelPx = 0, gap = 8 }

                rows =
                    (count + fit.cols - 1) // fit.cols

                usedWidth =
                    fit.cols * fit.cardWidth + (fit.cols - 1) * 8

                usedHeight =
                    toFloat rows * toFloat fit.cardWidth * 3 / 4 + toFloat ((rows - 1) * 8)
            in
            fit.cardWidth > 0 && usedWidth <= screen.width && usedHeight <= toFloat screen.height

        colsFor screen count =
            (BuildGame.fitGrid { count = count, width = screen.width, height = screen.height, aspect = 4 / 3, labelPx = 0, gap = 8 }).cols

        screens =
            [ { width = 1920, height = 1080 - 140 }, { width = 390, height = 844 - 80 } ]
    in
    describe "fitGrid"
        [ test "1, 12 and 50 cards fit 1920×1080 and 390×844 without scrolling" <|
            \_ ->
                Expect.equal (List.repeat 6 True)
                    (List.concatMap (\screen -> List.map (fits screen) [ 1, 12, 50 ]) screens)
        , test "columns never decrease as cards are added" <|
            \_ ->
                Expect.equal [ True, True ]
                    (List.map
                        (\screen ->
                            let
                                cols =
                                    List.map (colsFor screen) (List.range 1 50)
                            in
                            List.map2 (<=) cols (List.drop 1 cols) |> List.all identity
                        )
                        screens
                    )
        , test "50 cards on a 1920×1080 projector are still readable" <|
            \_ ->
                Expect.atLeast 150 (BuildGame.fitGrid { count = 50, width = 1896, height = 916, aspect = 4 / 3, labelPx = 0, gap = 8 }).cardWidth
        ]



-- ── Share dialog ──────────────────────────────────────────────────────────────


withClock : ShareModal.Model -> ShareModal.Model
withClock =
    ShareModal.update (ShareModal.SetClock Time.utc (Time.millisToPosix tenAm))


setBuild : ShareModal.Build
setBuild =
    let
        doc =
            Document.empty
                |> Document.addPlacement "" { part = "3001.dat", color = 4, matrix = Mat4.makeTranslate (vec3 0 -24 0) }
                |> Tuple.first
    in
    { baseUrl = "https://example.com/play/#b/abc"
    , free = False
    , document = doc
    , inventory = [ { part = "3001.dat", color = 4, count = 3 } ]
    }


config : ShareModal.Build -> ShareModal.Config String
config build =
    { language = Fi
    , baseUrl = build.baseUrl
    , free = build.free
    , document = build.document
    , inventory = build.inventory
    , liveBroadcasting = False
    , liveWatchUrl = Nothing
    , liveViewerCount = 0
    , onToggleBroadcast = "broadcast"
    , onClose = "close"
    , onSelectKind = \_ -> "kind"
    , onCopyUrl = "copy"
    , onToggleReverseSharing = "reverse"
    , onCopyParticipantUrl = "copyParticipant"
    , onCopyHostUrl = "copyHost"
    , onToggleQr = "qr"
    , toMsg = \_ -> "sub"
    , onCreateCompetition = "create"
    , onCopyText = \url -> "copy:" ++ url
    }


created : ShareModal.Model
created =
    ShareModal.initWithRoomId "ROOM123" Game
        |> withClock
        |> ShareModal.update ShareModal.GameCreating
        |> ShareModal.update (ShareModal.GameCreated { roomId = "K7P2X4Q", hostKey = "abcdefghijklmnopqrstuvwxyz_-0123" })


createField : String -> Decode.Decoder a -> ShareModal.Build -> ShareModal.Model -> Maybe a
createField name decoder build model =
    ShareModal.createCommand build model
        |> Maybe.andThen (Decode.decodeValue (Decode.field name decoder) >> Result.toMaybe)


shareModalTests : Test
shareModalTests =
    describe "share dialog"
        [ test "Competition is offered for every build" <|
            \_ ->
                Expect.equal [ True, True, True ]
                    (List.map (List.member Game << ShareModal.availableKinds)
                        [ { free = True, hasInventory = False, hasPlacedUnglued = False }
                        , { free = False, hasInventory = True, hasPlacedUnglued = True }
                        , { free = False, hasInventory = False, hasPlacedUnglued = False }
                        ]
                    )
        , test "a fixed model's competition starts from free building" <|
            \_ ->
                Expect.equal [ FreeBuilding ]
                    (ShareModal.gameBaseKinds { free = False, hasInventory = False, hasPlacedUnglued = False })
        , test "links come from the created room: participant, spectator, host, host view" <|
            \_ ->
                Expect.equal
                    [ "https://example.com/play/#/game/K7P2X4Q"
                    , "https://example.com/play/#/game/K7P2X4Q/watch"
                    , "https://example.com/play/#/game/K7P2X4Q/host/abcdefghijklmnopqrstuvwxyz_-0123"
                    , "https://example.com/play/#/game/K7P2X4Q/host"
                    ]
                    [ ShareModal.gameParticipantUrl setBuild.baseUrl "K7P2X4Q"
                    , ShareModal.gameSpectatorUrl setBuild.baseUrl "K7P2X4Q"
                    , ShareModal.gameHostUrl setBuild.baseUrl { roomId = "K7P2X4Q", hostKey = "abcdefghijklmnopqrstuvwxyz_-0123" }
                    , ShareModal.gameHostViewUrl setBuild.baseUrl "K7P2X4Q"
                    ]
        , test "after creation the dialog shows the three links and locks the settings" <|
            \_ ->
                ShareModal.view (config setBuild) created
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ Selector.attribute (attr "data-testid" "game-participant-card-url") ]
                            >> Query.has [ Selector.attribute (value "https://example.com/play/#/game/K7P2X4Q") ]
                        , Query.find [ Selector.attribute (attr "data-testid" "game-spectator-card-url") ]
                            >> Query.has [ Selector.attribute (value "https://example.com/play/#/game/K7P2X4Q/watch") ]
                        , Query.has [ Selector.attribute (attr "data-testid" "game-show-host-link") ]
                        , Query.hasNot [ Selector.attribute (attr "data-testid" "game-host-card") ]
                        , Query.find [ Selector.attribute (attr "data-testid" "game-max-participants") ]
                            >> Query.has [ Selector.disabled True ]
                        , Query.find [ Selector.attribute (attr "data-testid" "game-build-minutes") ]
                            >> Query.has [ Selector.disabled True ]
                        , Query.hasNot [ Selector.attribute (attr "data-testid" "game-create") ]
                        ]
        , test "the host link shows only when asked for; its open button leaves the key out of the address" <|
            \_ ->
                ShareModal.view (config setBuild) (ShareModal.update ShareModal.ToggleHostLink created)
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ Selector.attribute (attr "data-testid" "game-host-card-url") ]
                            >> Query.has [ Selector.attribute (value "https://example.com/play/#/game/K7P2X4Q/host/abcdefghijklmnopqrstuvwxyz_-0123") ]
                        , Query.find [ Selector.attribute (attr "data-testid" "game-host-card-open") ]
                            >> Query.has [ Selector.attribute (href "https://example.com/play/#/game/K7P2X4Q/host") ]
                        ]
        , test "a set starter from grouped loose parts carries no loose submodel reference" <|
            \_ ->
                let
                    ( withA, a ) =
                        Document.addPlacement "" { part = "3001.dat", color = 4, matrix = Mat4.makeTranslate (vec3 0 -24 0) } setBuild.document

                    grouped =
                        Document.groupIntoSubmodel "group" [ a, 1 ] withA

                    build =
                        { setBuild | document = grouped }

                    starter =
                        createField "starter" (Decode.list Decode.int) build (withClock (ShareModal.init Game) |> ShareModal.update (ShareModal.SetGameBase PartialSet))
                in
                case starter |> Maybe.andThen Studio.HashPayload.decodeBytes of
                    Just payload ->
                        Expect.equal ( 1, 2 ) ( List.length payload.document.submodels, List.length (Document.placements payload.document) )

                    Nothing ->
                        Expect.fail "no starter"
        , test "a set base with an empty kit cannot be created, and says why" <|
            \_ ->
                let
                    allGlued =
                        { setBuild | free = True, inventory = [], document = List.foldl (\pl d -> Document.setGlued True pl.id d) setBuild.document (Document.placements setBuild.document) }

                    sm =
                        withClock (ShareModal.init Game) |> ShareModal.update (ShareModal.SetGameBase PartsSet)
                in
                Expect.all
                    [ \_ -> Expect.equal Nothing (ShareModal.createCommand allGlued sm)
                    , \_ -> Expect.notEqual Nothing (ShareModal.gameStarterProblem En allGlued sm)
                    , \_ ->
                        ShareModal.view (config allGlued) sm
                            |> Query.fromHtml
                            |> Query.find [ Selector.attribute (attr "data-testid" "game-create") ]
                            |> Query.has [ Selector.disabled True ]
                    , \_ -> Expect.equal Nothing (ShareModal.gameStarterProblem En allGlued (ShareModal.update (ShareModal.SetGameBase FreeBuilding) sm))
                    ]
                    ()
        , test "before creation there are no links, only the create button" <|
            \_ ->
                ShareModal.view (config setBuild) (withClock (ShareModal.init Game))
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.attribute (attr "data-testid" "game-create") ]
                        , Query.hasNot [ Selector.attribute (attr "data-testid" "game-participant-card") ]
                        ]
        , test "the seat limit is clamped to 50 and bad input ignored" <|
            \_ ->
                let
                    sm =
                        ShareModal.init Game
                            |> ShareModal.update (ShareModal.SetGameMaxParticipants "500")
                            |> ShareModal.update (ShareModal.SetGameBuildMinutes "abc")
                in
                Expect.equal ( 50, 15 ) ( sm.gameMaxParticipants, sm.gameBuildMinutes )
        , test "the create command waits for the clock" <|
            \_ -> Expect.equal Nothing (ShareModal.createCommand setBuild (ShareModal.init Game))
        , test "the create command carries the settings and the chosen starting point's payload" <|
            \_ ->
                let
                    sm =
                        ShareModal.init Game
                            |> withClock
                            |> ShareModal.update (ShareModal.SetGameMaxParticipants "6")
                            |> ShareModal.update (ShareModal.SetGameStartTime "11:00")
                            |> ShareModal.update (ShareModal.SetGameBuildMinutes "20")
                            |> ShareModal.update (ShareModal.SetGameBase PartialSet)
                in
                Expect.all
                    [ \m -> Expect.equal (Just "create") (createField "cmd" Decode.string setBuild m)
                    , \m ->
                        Expect.equal (Just ( 6, tenAm - 30000 + 3600000, 20 ))
                            (createField "settings"
                                (Decode.map3 (\a b c -> ( a, b, c ))
                                    (Decode.field "maxParticipants" Decode.int)
                                    (Decode.field "startAt" Decode.int)
                                    (Decode.field "buildMinutes" Decode.int)
                                )
                                setBuild
                                m
                            )
                    , \m ->
                        Expect.equal (Just (Link.partialSetPayload setBuild.document setBuild.inventory))
                            (createField "starter" (Decode.list Decode.int) setBuild m)
                    , \m -> Expect.equal Nothing (createField "totp" Decode.string setBuild m)
                    , \m -> Expect.equal (Just False) (createField "settings" (Decode.field "namesShown" Decode.bool) setBuild m)
                    ]
                    sm
        , test "a parts-set starting point sends the parts set payload" <|
            \_ ->
                Expect.equal (Just (Link.setSharePayload setBuild.document setBuild.inventory))
                    (createField "starter" (Decode.list Decode.int) setBuild (withClock (ShareModal.init Game) |> ShareModal.update (ShareModal.SetGameBase PartsSet)))
        , test "glue through a glued submodel is made direct in the starter" <|
            \_ ->
                let
                    twoFiles =
                        { submodels = [ { name = "main.ldr", entries = [] }, { name = "wall.ldr", entries = [] } ]
                        , nextId = 1
                        , touched = Document.empty.touched
                        }

                    ( withMember, _ ) =
                        Document.addPlacement "wall.ldr" { part = "3001.dat", color = 4, matrix = Mat4.identity } twoFiles

                    ( withRef, refId ) =
                        Document.addPlacement "main.ldr" { part = "wall.ldr", color = 16, matrix = Mat4.identity } withMember

                    doc =
                        Document.setGlued True refId withRef

                    build =
                        { setBuild | document = doc, inventory = [ { part = "3003.dat", color = 1, count = 1 } ] }

                    starter =
                        ShareModal.gameStarterPayload build (withClock (ShareModal.init Game) |> ShareModal.update (ShareModal.SetGameBase PartsSet))
                in
                -- The wall's own brick arrives glued, so it never counts against the kit.
                case Studio.HashPayload.decodeBytes starter of
                    Just payload ->
                        Expect.equal 2 (Set.size (Document.gluedIds payload.document))

                    Nothing ->
                        Expect.fail "starter does not decode"
        , test "a verification code request shows the code field; a 6-digit code is sent, never kept" <|
            \_ ->
                let
                    asked =
                        withClock (ShareModal.init Game)
                            |> ShareModal.update ShareModal.GameCreating
                            |> ShareModal.update (ShareModal.GameCreateFailed "totp_required")

                    typed =
                        ShareModal.update (ShareModal.SetGameTotp "12a3 456 7") asked

                    createdAfter =
                        ShareModal.update (ShareModal.GameCreated { roomId = "K7P2X4Q", hostKey = "k" }) typed
                in
                Expect.all
                    [ \_ ->
                        ShareModal.view (config setBuild) asked
                            |> Query.fromHtml
                            |> Query.find [ Selector.attribute (attr "data-testid" "game-totp") ]
                            |> Query.has [ Selector.attribute (attr "autocomplete" "one-time-code"), Selector.attribute (attr "inputmode" "numeric") ]
                    , \_ -> Expect.equal "123456" typed.gameTotp
                    , \_ -> Expect.equal (Just "123456") (createField "totp" Decode.string setBuild typed)
                    , \_ -> Expect.equal "" createdAfter.gameTotp
                    , \_ -> Expect.equal "" (ShareModal.update (ShareModal.GameCreateFailed "totp_invalid") typed).gameTotp
                    ]
                    ()
        , test "errors are localized" <|
            \_ ->
                Expect.equal
                    [ "Liian monta kisaa juuri nyt, yritä myöhemmin."
                    , "Too many competitions right now, try again later."
                    , "Liian monta kisaa juuri nyt, yritä myöhemmin."
                    , "The verification code is not valid. Check it and try again."
                    , "This starting point cannot be used in a competition: its kit does not add up, or glued parts are turned in a way the competition server does not accept. Try another starting point."
                    ]
                    [ ShareModal.gameErrorText Fi "rate_limited"
                    , ShareModal.gameErrorText En "quota_exceeded"
                    , ShareModal.gameErrorText Fi "quota_exceeded"
                    , ShareModal.gameErrorText En "totp_invalid"
                    , ShareModal.gameErrorText En "bad_starter"
                    ]
        , test "the error shows in the dialog" <|
            \_ ->
                ShareModal.view (config setBuild)
                    (withClock (ShareModal.init Game) |> ShareModal.update (ShareModal.GameCreateFailed "rate_limited"))
                    |> Query.fromHtml
                    |> Query.find [ Selector.attribute (attr "data-testid" "game-error") ]
                    |> Query.has [ Selector.text "Liian monta kisaa juuri nyt, yritä myöhemmin." ]
        , test "New competition unlocks the settings" <|
            \_ ->
                Expect.equal ( Nothing, False ) ( (ShareModal.update ShareModal.ResetGame created).gameCreated, (ShareModal.update ShareModal.ResetGame created).gameCreating )
        ]


attr : String -> String -> Html.Attribute msg
attr =
    Html.Attributes.attribute


value : String -> Html.Attribute msg
value =
    Html.Attributes.value


href : String -> Html.Attribute msg
href =
    Html.Attributes.href
