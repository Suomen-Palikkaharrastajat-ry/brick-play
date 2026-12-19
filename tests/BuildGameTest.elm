module BuildGameTest exposing (suite)

{-| Tests for the timed building game: settings and links (`BuildGame`,
`ShareModal`) and the participant's lock around the building time (`Main`).
-}

import BuildGame exposing (Phase(..))
import Expect
import LDraw.Document as Document
import Main exposing (Flags, Model, Msg(..), init, remainingCount, update)
import ShareModal exposing (ShareKind(..))
import Test exposing (Test, describe, test)
import Time


suite : Test
suite =
    describe "Build game"
        [ settingsTests
        , clockTests
        , shareModalTests
        , participantTests
        ]


settings : BuildGame.Settings
settings =
    { maxParticipants = 8, startAt = 1766150400000, buildMinutes = 15 }


settingsTests : Test
settingsTests =
    describe "settings"
        [ test "encode writes max.startSeconds.minutes" <|
            \_ -> Expect.equal "8.1766150400.15" (BuildGame.encode settings)
        , test "decode reads what encode writes" <|
            \_ -> Expect.equal (Just settings) (BuildGame.decode (BuildGame.encode settings))
        , test "decode rejects malformed segments" <|
            \_ ->
                Expect.equal [ Nothing, Nothing, Nothing, Nothing ]
                    (List.map BuildGame.decode [ "", "8.1766150400", "x.1.15", "0.1766150400.15" ])
        , test "fromHash reads game and grid routes, not play" <|
            \_ ->
                Expect.equal [ Just settings, Just settings, Nothing, Nothing ]
                    (List.map BuildGame.fromHash
                        [ "https://x/#/game/ROOM123/8.1766150400.15/b/abc"
                        , "#/grid/ROOM123/8.1766150400.15"
                        , "#/play/ROOM123/b/abc"
                        , "#/grid/ROOM123"
                        ]
                    )
        , test "phase runs waiting, building, finished" <|
            \_ ->
                Expect.equal
                    [ Waiting 1000, Building (15 * 60000), Building 1, Finished ]
                    (List.map (\t -> BuildGame.phase t settings)
                        [ settings.startAt - 1000
                        , settings.startAt
                        , BuildGame.endAt settings - 1
                        , BuildGame.endAt settings
                        ]
                    )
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
        , test "the current minute stays today" <|
            \_ -> Expect.equal (tenAm - 30000) (BuildGame.startAtFromClock Time.utc tenAm "10:00")
        , test "an empty time means now" <|
            \_ -> Expect.equal tenAm (BuildGame.startAtFromClock Time.utc tenAm "")
        , test "clockText shows local HH:MM" <|
            \_ -> Expect.equal "10:00" (BuildGame.clockText Time.utc tenAm)
        ]


build : ShareModal.Build
build =
    { baseUrl = "https://example.com/"
    , free = True
    , document = Document.empty
    , inventory = []
    }


withClock : ShareModal.Model -> ShareModal.Model
withClock =
    ShareModal.update (ShareModal.SetClock Time.utc (Time.millisToPosix tenAm))


shareModalTests : Test
shareModalTests =
    describe "share dialog"
        [ test "Game is offered for every build" <|
            \_ ->
                Expect.equal [ True, True, True ]
                    (List.map (List.member Game << ShareModal.availableKinds)
                        [ { free = True, hasInventory = False, hasPlacedUnglued = False }
                        , { free = False, hasInventory = True, hasPlacedUnglued = True }
                        , { free = False, hasInventory = False, hasPlacedUnglued = False }
                        ]
                    )
        , test "a fixed model's game starts from free building" <|
            \_ ->
                Expect.equal [ FreeBuilding ]
                    (ShareModal.gameBaseKinds { free = False, hasInventory = False, hasPlacedUnglued = False })
        , test "reverse sharing does not apply to Game" <|
            \_ -> Expect.equal False (ShareModal.isReverseSharingApplicable Game)
        , test "links wait for the clock" <|
            \_ -> Expect.equal Nothing (ShareModal.gameParticipantUrl build (ShareModal.init Game))
        , test "the clock fills a start time and a fresh room" <|
            \_ ->
                let
                    sm =
                        withClock (ShareModal.init Game)
                in
                Expect.all
                    [ \m -> Expect.equal "10:10" m.gameStartTime
                    , \m -> Expect.notEqual ShareModal.defaultReverseRoomId m.reverseRoomId
                    , \m -> Expect.equal 7 (String.length m.reverseRoomId)
                    ]
                    sm
        , test "participant and host links carry the settings" <|
            \_ ->
                let
                    sm =
                        ShareModal.initWithRoomId "ROOM123" Game
                            |> withClock
                            |> ShareModal.update (ShareModal.SetGameMaxParticipants "6")
                            |> ShareModal.update (ShareModal.SetGameStartTime "11:00")
                            |> ShareModal.update (ShareModal.SetGameBuildMinutes "20")

                    segment =
                        "6." ++ String.fromInt ((tenAm - 30000 + 3600000) // 1000) ++ ".20"
                in
                Expect.all
                    [ \m ->
                        ShareModal.gameParticipantUrl build m
                            |> Maybe.map (String.startsWith ("https://example.com/#/game/ROOM123/" ++ segment ++ "/b/"))
                            |> Expect.equal (Just True)
                    , \m ->
                        ShareModal.gameHostUrl build m
                            |> Expect.equal (Just ("https://example.com/#/grid/ROOM123/" ++ segment))
                    ]
                    sm
        , test "settings are clamped and bad input ignored" <|
            \_ ->
                let
                    sm =
                        ShareModal.init Game
                            |> ShareModal.update (ShareModal.SetGameMaxParticipants "500")
                            |> ShareModal.update (ShareModal.SetGameBuildMinutes "abc")
                in
                Expect.equal ( 99, 15 ) ( sm.gameMaxParticipants, sm.gameBuildMinutes )
        ]


flags : String -> Flags
flags hash =
    { ldrawBase = "/ldraw"
    , ldrawFallbackBase = ""
    , initialHash = hash
    , initialBytes = Nothing
    , supportsPointerEvents = True
    , hintSeen = False
    , coarsePointer = False
    , language = Just "en"
    , testApiEnabled = False
    , baseUrl = Nothing
    }


{-| A game participant with a ten-brick kit.
-}
participant : Model
participant =
    let
        url =
            ShareModal.computeReverseParticipantUrl
                "https://example.com/"
                "ROOM123"
                PartsSet
                False
                Document.empty
                [ { part = "3001.dat", color = 14, count = 10 } ]
                |> String.replace "#/play/ROOM123/" ("#/game/ROOM123/" ++ BuildGame.encode settings ++ "/")
    in
    Tuple.first (init (flags url))


at : Int -> Model -> Model
at millis model =
    Tuple.first (update (ReverseHostTick (Time.millisToPosix millis)) model)


addFirst : Model -> Model
addFirst model =
    case model.inventory of
        first :: _ ->
            Tuple.first (update (AddPart first) model)

        [] ->
            model


participantTests : Test
participantTests =
    describe "participant"
        [ test "a game link opens as a participant with the settings and kit" <|
            \_ ->
                Expect.equal ( Just "ROOM123", Just settings, 10 )
                    ( participant.reverseParticipantRoom, participant.game, remainingCount participant )
        , test "building is closed before the start" <|
            \_ -> Expect.equal 10 (remainingCount (addFirst (at (settings.startAt - 5000) participant)))
        , test "building is open during the building time" <|
            \_ -> Expect.equal 9 (remainingCount (addFirst (at (settings.startAt + 5000) participant)))
        , test "building is closed after the end" <|
            \_ -> Expect.equal 10 (remainingCount (addFirst (at (BuildGame.endAt settings) participant)))
        , test "the host's clock decides" <|
            \_ ->
                let
                    synced =
                        Tuple.first (update (GameClockSynced 10000) (at (settings.startAt - 5000) participant))
                in
                Expect.equal 9 (remainingCount (addFirst synced))
        , test "a full room closes building" <|
            \_ ->
                let
                    full =
                        Tuple.first (update (ReverseStatusChanged "full") (at (settings.startAt + 5000) participant))
                in
                Expect.equal 10 (remainingCount (addFirst full))
        , test "a game grid link opens the host grid with the settings" <|
            \_ ->
                let
                    host =
                        Tuple.first (init (flags ("#/grid/ROOM123/" ++ BuildGame.encode settings)))
                in
                Expect.equal ( Just "ROOM123", Just settings ) ( host.reverseHostRoom, host.game )
        ]
