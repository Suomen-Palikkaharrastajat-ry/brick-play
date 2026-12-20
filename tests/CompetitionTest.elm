module CompetitionTest exposing (suite)

{-| Competition mode in `Main`: a participant's board and kit come from the
server and are locked outside building time by the server's clock; spectators
merge partial seat updates.
-}

import Competition
import Dict
import Expect
import Html
import Html.Attributes
import I18n
import Json.Encode as Encode
import LDraw.Document as Document
import Link
import Main exposing (Flags, Model, Msg(..), init, remainingCount, setBuildAllowed, update, view)
import Math.Matrix4 as Mat4
import Math.Vector3 exposing (vec3)
import Studio.Core as Core
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector
import Time


suite : Test
suite =
    describe "Competition in Main"
        [ participantTests
        , setEditingTests
        , spectatorTests
        , extendTests
        , exportTests
        , stageTests
        , namesTests
        ]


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
    , baseUrl = Just "https://example.com/"
    , playerName = Just "Aino"
    , reducedMotion = False
    , competition = competition
    }


kit : List { part : String, color : Int, count : Int }
kit =
    [ { part = "3001.dat", color = 14, count = 10 } ]


setStarter : List Int
setStarter =
    Link.setSharePayload Document.empty kit


settingsJson : Encode.Value
settingsJson =
    Encode.object
        [ ( "maxParticipants", Encode.int 2 )
        , ( "startAt", Encode.int startAt )
        , ( "endAt", Encode.int endAt )
        , ( "buildMinutes", Encode.int 15 )
        ]


send : List ( String, Encode.Value ) -> Model -> Model
send fields model =
    Tuple.first (update (CompetitionEvent (Encode.object fields)) model)


welcome : List Int -> Model -> Model
welcome =
    welcomeAs "set"


welcomeAs : String -> List Int -> Model -> Model
welcomeAs kind starter =
    send
        [ ( "type", Encode.string "welcome" )
        , ( "roomId", Encode.string "K7P2X4Q" )
        , ( "now", Encode.int startAt )
        , ( "kind", Encode.string kind )
        , ( "settings", settingsJson )
        , ( "seatsTaken", Encode.int 0 )
        , ( "starterBytes", Encode.list Encode.int starter )
        ]


joined : List ( String, Encode.Value ) -> Model -> Model
joined extra =
    send
        ([ ( "type", Encode.string "joined" )
         , ( "seat", Encode.int 1 )
         , ( "name", Encode.string "Aino" )
         , ( "resumed", Encode.bool False )
         , ( "now", Encode.int startAt )
         , ( "settings", settingsJson )
         , ( "bricks", Encode.int 0 )
         ]
            ++ extra
        )


{-| Local and server clocks agree; `at` moves the local clock.
-}
at : Int -> Model -> Model
at millis model =
    Tuple.first (update (CompetitionClock millis (Time.millisToPosix millis)) model)


{-| A participant link that still carries an old free-building payload: it must
be ignored.
-}
participant : Model
participant =
    Tuple.first
        (init
            (flags ("#/game/K7P2X4Q/b/" ++ "QkYBAAAAAAA")
                (Just { roomId = "K7P2X4Q", role = "participant" })
            )
        )


addFirst : Model -> Model
addFirst model =
    case model.inventory of
        first :: _ ->
            Tuple.first (update (AddPart first) model)

        [] ->
            model


seated : Model
seated =
    participant |> welcome setStarter |> joined [] |> at (startAt + 5000)


participantTests : Test
participantTests =
    describe "participant"
        [ test "the route opens a participant with an empty free board and the stored name" <|
            \_ ->
                Expect.equal ( Just Competition.Participant, True, [] )
                    ( Maybe.map .role participant.competition, participant.free, participant.inventory )
        , test "welcome's set starter gives the counted dock from the server kit, whatever the URL said" <|
            \_ ->
                let
                    welcomed =
                        welcome setStarter participant
                in
                Expect.equal ( False, kit ) ( welcomed.free, welcomed.inventory )
        , test "building is locked before joining, even during building time" <|
            \_ ->
                Expect.equal 10 (remainingCount (addFirst (participant |> welcome setStarter |> at (startAt + 5000))))
        , test "building is open while seated and building" <|
            \_ -> Expect.equal 9 (remainingCount (addFirst seated))
        , test "building is locked before the start" <|
            \_ -> Expect.equal 10 (remainingCount (addFirst (at (startAt - 5000) seated)))
        , test "the server clock decides, not the device clock" <|
            \_ ->
                let
                    -- The device is ten minutes behind: by its own clock the
                    -- competition has not started.
                    skewed =
                        participant
                            |> welcome setStarter
                            |> joined []
                            |> (\m -> Tuple.first (update (CompetitionClock (startAt + 5000) (Time.millisToPosix (startAt + 5000 - 600000))) m))
                in
                Expect.equal 9 (remainingCount (addFirst skewed))
        , test "after the end building is locked and the final build is marked sent" <|
            \_ ->
                let
                    ended =
                        seated |> addFirst |> at endAt
                in
                Expect.all
                    [ \m -> Expect.equal 9 (remainingCount (addFirst m))
                    , \m -> Expect.equal (Just True) (Maybe.map .finalSent m.competition)
                    ]
                    ended
        , test "joined with a stored model restores it" <|
            \_ ->
                let
                    built =
                        Document.empty
                            |> Document.addPlacement "" { part = "3001.dat", color = 14, matrix = Mat4.makeTranslate (vec3 0 -24 0) }
                            |> Tuple.first

                    restored =
                        participant
                            |> welcome setStarter
                            |> joined [ ( "bytes", Encode.list Encode.int (Link.partialSetPayload built kit) ) ]
                            |> at (startAt + 5000)
                in
                Expect.equal 9 (remainingCount restored)
        , test "resync replaces the board with the last accepted build" <|
            \_ ->
                let
                    edited =
                        seated |> addFirst |> addFirst

                    resynced =
                        send [ ( "type", Encode.string "resync" ), ( "bytes", Encode.list Encode.int setStarter ) ] edited
                in
                Expect.equal ( 8, 10 ) ( remainingCount edited, remainingCount resynced )
        , test "a full competition shows the full notice and stays locked" <|
            \_ ->
                let
                    full =
                        participant
                            |> welcome setStarter
                            |> send [ ( "type", Encode.string "error" ), ( "code", Encode.string "full" ) ]
                            |> at (startAt + 5000)
                in
                Expect.all
                    [ \m -> Expect.equal 10 (remainingCount (addFirst m))
                    , \m ->
                        view m
                            |> Query.fromHtml
                            |> Query.find [ Selector.attribute (attr "game-overlay-title") ]
                            |> Query.has [ Selector.text "The competition is full" ]
                    ]
                    full
        , test "a second joined for the same seat (a reconnect) keeps the local board" <|
            \_ ->
                let
                    edited =
                        seated |> addFirst

                    rejoined =
                        joined [ ( "bytes", Encode.list Encode.int setStarter ), ( "resumed", Encode.bool True ) ] edited
                in
                Expect.equal (remainingCount edited) (remainingCount rejoined)
        , test "another tab taking the seat shows the replaced notice" <|
            \_ ->
                seated
                    |> send [ ( "type", Encode.string "status" ), ( "state", Encode.string "replaced" ) ]
                    |> view
                    |> Query.fromHtml
                    |> Query.find [ Selector.attribute (attr "game-overlay-title") ]
                    |> Query.has [ Selector.text "Open in another window" ]
        , test "the first join of a competition asks for the name, prefilled" <|
            \_ ->
                participant
                    |> welcome setStarter
                    |> send [ ( "type", Encode.string "namePrompt" ), ( "name", Encode.string "Veeti" ) ]
                    |> view
                    |> Query.fromHtml
                    |> Query.find [ Selector.attribute (attr "name-input") ]
                    |> Query.has
                        [ Selector.attribute (Html.Attributes.value "Veeti")
                        , Selector.attribute (Html.Attributes.attribute "aria-labelledby" "name-prompt-title")
                        ]
        , test "the overlay is announced to screen readers" <|
            \_ ->
                participant
                    |> send [ ( "type", Encode.string "status" ), ( "state", Encode.string "replaced" ) ]
                    |> view
                    |> Query.fromHtml
                    |> Query.find [ Selector.attribute (attr "game-overlay") ]
                    |> Query.has
                        [ Selector.attribute (Html.Attributes.attribute "role" "status")
                        , Selector.attribute (Html.Attributes.attribute "aria-live" "polite")
                        ]
        , test "time's up says saved only when the last build was accepted" <|
            \_ ->
                let
                    overlayText m =
                        view (at endAt m)
                            |> Query.fromHtml
                            |> Query.find [ Selector.attribute (attr "game-overlay") ]

                    unsaved =
                        send [ ( "type", Encode.string "saveState" ), ( "saved", Encode.bool False ) ] seated

                    saved =
                        send [ ( "type", Encode.string "accepted" ), ( "modelAt", Encode.int 1 ), ( "bricks", Encode.int 1 ), ( "saved", Encode.bool True ) ] unsaved
                in
                Expect.all
                    [ \_ -> overlayText saved |> Query.has [ Selector.text "Your build is saved." ]
                    , \_ -> overlayText unsaved |> Query.has [ Selector.text "Your latest changes may not have been saved." ]
                    ]
                    ()
        , test "the timer pill shows whether the build is saved" <|
            \_ ->
                seated
                    |> send [ ( "type", Encode.string "saveState" ), ( "saved", Encode.bool False ) ]
                    |> view
                    |> Query.fromHtml
                    |> Query.find [ Selector.attribute (attr "save-state") ]
                    |> Query.has [ Selector.text "Saving…" ]
        , test "name_required shows the name prompt" <|
            \_ ->
                participant
                    |> welcome setStarter
                    |> send [ ( "type", Encode.string "error" ), ( "code", Encode.string "name_required" ) ]
                    |> view
                    |> Query.fromHtml
                    |> Query.has [ Selector.attribute (attr "name-prompt") ]
        ]


selectAll : Model -> Model
selectAll model =
    { model | studio = Core.selectAll model.studio }


freeStarter : List Int
freeStarter =
    Link.freePayload Document.empty


placementCount : Model -> Int
placementCount model =
    List.length (Document.placements model.studio.document)


colours : Model -> List Int
colours model =
    List.map .color (Document.placements model.studio.document)


setEditingTests : Test
setEditingTests =
    let
        built =
            seated |> addFirst |> addFirst |> selectAll

        freeBuilt =
            participant
                |> welcomeAs "free" freeStarter
                |> joined
                    [ ( "bytes"
                      , Encode.list Encode.int
                            (Link.freePayload
                                (Document.empty
                                    |> Document.addPlacement "" { part = "3001.dat", color = 4, matrix = Mat4.makeTranslate (vec3 0 -24 0) }
                                    |> Tuple.first
                                )
                            )
                      )
                    ]
                |> at (startAt + 5000)
                |> selectAll

        after msg model =
            Tuple.first (update msg model)
    in
    describe "set competition editing"
        [ test "duplicate, paste, group, ungroup and group lock do nothing" <|
            \_ ->
                let
                    copied =
                        after Copy built
                in
                Expect.equal (List.repeat 6 (placementCount built))
                    (List.map (\msg -> placementCount (after msg copied))
                        [ Duplicate, Paste, Group, Ungroup, ToggleGroupLock, StudioMsg Core.DuplicateSelection ]
                    )
        , test "grouping is blocked: no submodel appears" <|
            \_ -> Expect.equal 1 (List.length (after Group built).studio.document.submodels)
        , test "recolouring the selection is blocked" <|
            \_ -> Expect.equal (colours built) (colours (after (SetPaintColour 4) built))
        , test "in a free competition recolouring and duplicating work" <|
            \_ ->
                Expect.all
                    [ \m -> Expect.equal [ 1 ] (colours (after (SetPaintColour 1) m))
                    , \m -> Expect.equal (placementCount m + 1) (placementCount (after Duplicate m))
                    ]
                    freeBuilt
        , test "the safety net refuses boards the server would reject" <|
            \_ ->
                let
                    doc =
                        built.studio.document

                    brick y =
                        { part = "3001.dat", color = 14, matrix = Mat4.makeTranslate (vec3 0 y 0) }

                    overKit =
                        List.foldl (\y d -> Tuple.first (Document.addPlacement "" (brick y) d)) doc (List.map toFloat (List.range 1 9) |> List.map ((*) -24))

                    foreignColour =
                        Tuple.first (Document.addPlacement "" { part = "3001.dat", color = 4, matrix = Mat4.identity } doc)

                    grouped =
                        Document.groupIntoSubmodel "g" (List.map .id (Document.placements doc)) doc
                in
                Expect.equal [ True, False, False, False ]
                    (List.map (setBuildAllowed built) [ doc, overKit, foreignColour, grouped ])
        ]


spectator : Model
spectator =
    Tuple.first (init (flags "#/game/K7P2X4Q/watch" (Just { roomId = "K7P2X4Q", role = "spectator" })))
        |> welcome setStarter


seat : List ( String, Encode.Value ) -> Model -> Model
seat extra =
    send
        ([ ( "type", Encode.string "seat" )
         , ( "seat", Encode.int 3 )
         , ( "name", Encode.string "Veeti" )
         , ( "online", Encode.bool True )
         , ( "bricks", Encode.int 2 )
         ]
            ++ extra
        )


spectatorTests : Test
spectatorTests =
    describe "spectator"
        [ test "a partial seat keeps the thumbnail when only the model changes" <|
            \_ ->
                let
                    watched =
                        spectator
                            |> seat [ ( "bytes", Encode.list Encode.int [ 1 ] ), ( "thumb", Encode.string "data:image/webp;base64,AA" ) ]
                            |> seat [ ( "bytes", Encode.list Encode.int [ 2 ] ), ( "bricks", Encode.int 5 ) ]
                            |> seat [ ( "online", Encode.bool False ) ]
                in
                Expect.equal
                    (Just { seat = 3, name = Just "Veeti", anon = Nothing, online = False, bricks = 2, bytes = [ 2 ], thumbnail = "data:image/webp;base64,AA", modelAt = Nothing })
                    (watched.competition |> Maybe.andThen (\c -> Dict.get 3 c.seats))
        , test "seat_removed drops the card" <|
            \_ ->
                spectator
                    |> seat []
                    |> send [ ( "type", Encode.string "seat_removed" ), ( "seat", Encode.int 3 ) ]
                    |> .competition
                    |> Maybe.map (.seats >> Dict.isEmpty)
                    |> Expect.equal (Just True)
        , test "the grid shows the seat with name, number and bricks; host_ok adds kick" <|
            \_ ->
                let
                    watched =
                        spectator |> seat []
                in
                Expect.all
                    [ \m ->
                        view m
                            |> Query.fromHtml
                            |> Query.find [ Selector.attribute (attr "competition-card") ]
                            |> Query.has [ Selector.text "Veeti #3", Selector.text "· 2 bricks" ]
                    , \m ->
                        view m
                            |> Query.fromHtml
                            |> Query.hasNot [ Selector.attribute (attr "kick-seat-btn") ]
                    , \m ->
                        view (send [ ( "type", Encode.string "host_ok" ) ] m)
                            |> Query.fromHtml
                            |> Query.has [ Selector.attribute (attr "kick-seat-btn") ]
                    ]
                    watched
        , test "#/game/ROOM/host without a stored key watches and says the host key is missing" <|
            \_ ->
                Tuple.first (init (flags "#/game/K7P2X4Q/host" (Just { roomId = "K7P2X4Q", role = "hostMissing" })))
                    |> welcome setStarter
                    |> seat []
                    |> Expect.all
                        [ \m -> Expect.equal (Just Competition.Spectator) (Maybe.map .role m.competition)
                        , \m ->
                            view m
                                |> Query.fromHtml
                                |> Query.find [ Selector.attribute (attr "competition-host-key-missing") ]
                                |> Query.has [ Selector.text "Host key missing on this device." ]
                        , \m ->
                            view m
                                |> Query.fromHtml
                                |> Query.hasNot [ Selector.attribute (attr "kick-seat-btn") ]
                        ]
        , test "the spectator link and a host route with a stored key show no missing-key notice" <|
            \_ ->
                let
                    keyed =
                        Tuple.first (init (flags "#/game/K7P2X4Q/host" (Just { roomId = "K7P2X4Q", role = "host" })))
                            |> welcome setStarter

                    noNotice m =
                        view m
                            |> Query.fromHtml
                            |> Query.hasNot [ Selector.attribute (attr "competition-host-key-missing") ]
                in
                Expect.all
                    [ \_ -> noNotice spectator
                    , \_ -> noNotice keyed
                    , \_ -> Expect.equal (Just Competition.Spectator) (Maybe.map .role spectator.competition)
                    , \_ -> Expect.equal (Just Competition.Spectator) (Maybe.map .role keyed.competition)
                    , \_ ->
                        Expect.equal (Just Competition.Host)
                            (Maybe.map .role (send [ ( "type", Encode.string "host_ok" ) ] keyed).competition)
                    ]
                    ()
        , test "presentation mode shows the QR lobby while waiting" <|
            \_ ->
                spectator
                    |> seat []
                    |> at (startAt - 60000)
                    |> update TogglePresentation
                    |> Tuple.first
                    |> view
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.attribute (attr "presentation-qr") ]
                        , Query.find [ Selector.attribute (attr "presentation-link") ]
                            >> Query.has [ Selector.text "example.com/#/game/K7P2X4Q" ]
                        ]
        , test "presentation mode fits the cards and shows a corner QR while building" <|
            \_ ->
                spectator
                    |> seat []
                    |> at (startAt + 60000)
                    |> update TogglePresentation
                    |> Tuple.first
                    |> view
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.attribute (attr "presentation-grid") ]
                        , Query.has [ Selector.attribute (attr "presentation-qr-badge") ]
                        , Query.find [ Selector.attribute (attr "presentation-timer") ]
                            >> Query.has [ Selector.text "14:00" ]
                        , Query.find [ Selector.attribute (attr "presentation-phase") ]
                            >> Query.has [ Selector.text "Time left 14:00" ]
                        ]
        , test "presentation mode after the end says time's up once (the big timer)" <|
            \_ ->
                spectator
                    |> seat []
                    |> at (startAt + 16 * 60000)
                    |> update TogglePresentation
                    |> Tuple.first
                    |> view
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ Selector.attribute (attr "presentation-timer") ]
                            >> Query.has [ Selector.text "Time's up" ]
                        , Query.hasNot [ Selector.attribute (attr "presentation-phase") ]
                        ]
        ]


host : Model
host =
    spectator |> send [ ( "type", Encode.string "host_ok" ) ]


settingsEvent : Int -> Int -> Int -> Model -> Model
settingsEvent start minutes now =
    send
        [ ( "type", Encode.string "settings" )
        , ( "now", Encode.int now )
        , ( "settings"
          , Encode.object
                [ ( "maxParticipants", Encode.int 2 )
                , ( "startAt", Encode.int start )
                , ( "endAt", Encode.int (start + minutes * 60000) )
                , ( "buildMinutes", Encode.int minutes )
                ]
          )
        ]


{-| Whether the view has an element with this test id.
-}
shows : Bool -> String -> Model -> Expect.Expectation
shows expected testId model =
    view model
        |> Query.fromHtml
        |> (if expected then
                Query.has [ Selector.attribute (attr testId) ]

            else
                Query.hasNot [ Selector.attribute (attr testId) ]
           )


extendTests : Test
extendTests =
    describe "+5 min (phase 2 F5)"
        [ test "only the host sees it, and only while building" <|
            \_ ->
                Expect.all
                    [ \_ -> shows False "extend-time" (spectator |> at (startAt + 60000))
                    , \_ -> shows False "extend-time" (host |> at (startAt - 60000))
                    , \_ -> shows True "extend-time" (host |> at (startAt + 60000))
                    , \_ -> shows False "extend-time" (host |> at (endAt + 1000))
                    , \_ -> shows False "extend-time" (seated |> at (startAt + 60000))
                    ]
                    ()
        , test "the host's presentation keeps the button; a spectator's doesn't" <|
            \_ ->
                let
                    presentAt m =
                        m |> at (startAt + 60000) |> update TogglePresentation |> Tuple.first
                in
                Expect.all
                    [ \_ -> shows True "extend-time" (presentAt host)
                    , \_ -> shows False "extend-time" (presentAt spectator)
                    ]
                    ()
        , test "enabled below the cap" <|
            \_ ->
                host
                    |> at (startAt + 60000)
                    |> view
                    |> Query.fromHtml
                    |> Query.find [ Selector.attribute (attr "extend-time") ]
                    |> Expect.all
                        [ Query.hasNot [ Selector.disabled True ], Query.has [ Selector.text "+5 min" ] ]
        , test "disabled when +5 would pass 120 minutes (116 + 5), enabled at 115 + 5" <|
            \_ ->
                let
                    button minutes =
                        host
                            |> settingsEvent startAt minutes (startAt + 60000)
                            |> at (startAt + 60000)
                            |> view
                            |> Query.fromHtml
                            |> Query.find [ Selector.attribute (attr "extend-time") ]
                in
                Expect.all
                    [ \_ -> button 116 |> Query.has [ Selector.disabled True ]
                    , \_ -> button 115 |> Query.hasNot [ Selector.disabled True ]
                    ]
                    ()
        , test "a later end with more minutes toasts the extension to everyone" <|
            \_ ->
                seated
                    |> settingsEvent startAt 20 (startAt + 5000)
                    |> .toast
                    |> Maybe.map .message
                    |> Expect.equal (Just "5 more minutes!")
        , test "a start_now schedule (new start) is not an extension" <|
            \_ ->
                spectator
                    |> at (startAt - 60000)
                    |> settingsEvent (startAt - 60000) 15 (startAt - 60000)
                    |> .toast
                    |> Expect.equal Nothing
        , test "the extension updates the schedule and the timer" <|
            \_ ->
                host
                    |> at (startAt + 60000)
                    |> settingsEvent startAt 20 (startAt + 60000)
                    |> update TogglePresentation
                    |> Tuple.first
                    |> view
                    |> Query.fromHtml
                    |> Query.find [ Selector.attribute (attr "presentation-timer") ]
                    |> Query.has [ Selector.text "19:00" ]
        , test "an extension that arrives after the local end reopens building and re-arms the final push" <|
            \_ ->
                let
                    -- The participant's clock passed the old end (final push
                    -- sent) just before the server accepted the host's +5.
                    ended =
                        seated |> addFirst |> at (endAt + 500)

                    reopened =
                        ended |> settingsEvent startAt 20 endAt |> at (endAt + 1000)

                    newEnd =
                        reopened |> at (startAt + 20 * 60000 + 500)
                in
                Expect.all
                    [ \_ -> Expect.equal (Just True) (Maybe.map .finalSent ended.competition)
                    , \_ -> Expect.equal (Just False) (Maybe.map .finalSent reopened.competition)
                    , \_ -> Expect.equal 8 (remainingCount (addFirst reopened))
                    , \_ -> shows False "game-overlay" reopened
                    , \_ -> Expect.equal (Just True) (Maybe.map .finalSent newEnd.competition)
                    ]
                    ()
        , test "limit_reached shows a localized toast" <|
            \_ ->
                host
                    |> send [ ( "type", Encode.string "error" ), ( "code", Encode.string "limit_reached" ) ]
                    |> .toast
                    |> Maybe.map .message
                    |> Expect.equal (Just "120-minute limit reached")
        , test "ExtendTime is ignored at the cap" <|
            \_ ->
                let
                    capped =
                        host |> settingsEvent startAt 116 (startAt + 60000) |> at (startAt + 60000)
                in
                Expect.equal capped (Tuple.first (update ExtendTime capped))
        ]


exportTests : Test
exportTests =
    describe "export buttons (phase 2 F4)"
        [ test "the host any time, spectators after the end, participants never" <|
            \_ ->
                let
                    withBuild =
                        seat [ ( "bytes", Encode.list Encode.int [ 1, 2 ] ) ]
                in
                Expect.all
                    [ \_ -> shows True "export-mpd" (host |> withBuild |> at (startAt - 60000))
                    , \_ -> shows True "export-mpd" (host |> withBuild |> at (startAt + 60000))
                    , \_ -> shows False "export-mpd" (spectator |> withBuild |> at (startAt + 60000))
                    , \_ -> shows True "export-mpd" (spectator |> withBuild |> at (endAt + 1000))
                    , \_ -> shows True "export-contact-sheet" (spectator |> withBuild |> at (endAt + 1000))
                    , \_ -> shows False "export-mpd" (seated |> at (endAt + 1000))
                    ]
                    ()
        , test "hidden while no seat has a build" <|
            \_ ->
                shows False "export-mpd" (host |> seat [] |> at (startAt + 60000))
        , test "the entries are the seats with a build, labelled with the visible name" <|
            \_ ->
                host
                    |> seat [ ( "bytes", Encode.list Encode.int [ 1, 2 ] ), ( "thumb", Encode.string "data:image/webp;base64,AA" ) ]
                    |> send [ ( "type", Encode.string "seat" ), ( "seat", Encode.int 4 ), ( "name", Encode.string "Eetu" ), ( "online", Encode.bool True ) ]
                    |> .competition
                    |> Maybe.map (Competition.exportEntries I18n.En)
                    |> Expect.equal
                        (Just [ { seat = 3, number = 3, label = "Veeti", bricks = 2, bytes = [ 1, 2 ], thumbnail = "data:image/webp;base64,AA" } ])
        ]


attr : String -> Html.Attribute msg
attr =
    Html.Attributes.attribute "data-testid"



-- ── Phase 2 stage 2: stage, spotlight, names toggle ──────────────────────────


{-| A seat with a display number and a build, no name (names hidden).
-}
anonSeat : Int -> Int -> List ( String, Encode.Value ) -> Model -> Model
anonSeat seatNo anon extra =
    send
        ([ ( "type", Encode.string "seat" )
         , ( "seat", Encode.int seatNo )
         , ( "anon", Encode.int anon )
         , ( "online", Encode.bool True )
         , ( "bricks", Encode.int 2 )
         , ( "modelAt", Encode.int (startAt + seatNo) )
         , ( "bytes", Encode.list Encode.int [ seatNo ] )
         ]
            ++ extra
        )


stageFrame : List ( String, Encode.Value ) -> Model -> Model
stageFrame spotlight =
    send
        [ ( "type", Encode.string "stage" )
        , ( "v", Encode.int 1 )
        , ( "view", Encode.string "spotlight" )
        , ( "spotlight", Encode.object spotlight )
        ]


auto8 : List ( String, Encode.Value )
auto8 =
    [ ( "seat", Encode.null ), ( "since", Encode.int startAt ), ( "intervalMs", Encode.int 8000 ) ]


namesFrame : Bool -> List ( Int, String ) -> Model -> Model
namesFrame shown names =
    send
        [ ( "type", Encode.string "names" )
        , ( "shown", Encode.bool shown )
        , ( "names", Encode.list (\( n, name ) -> Encode.object [ ( "seat", Encode.int n ), ( "name", Encode.string name ) ]) names )
        ]


{-| Two builds: seat 1 shows as "Build 5", seat 2 as "Build 2"; the spotlight
order (by display number) is seat 2, then seat 1.
-}
twoBuilds : Model -> Model
twoBuilds =
    anonSeat 1 5 [] >> anonSeat 2 2 []


present : Model -> Model
present m =
    Tuple.first (update TogglePresentation m)


spotlightOf : Model -> Maybe Int
spotlightOf m =
    m.competition |> Maybe.andThen .spotlightShown |> Maybe.map .seat


stageTests : Test
stageTests =
    describe "stage and spotlight (phase 2 F0/F1)"
        [ test "the presentation follows the stage: spotlight, then grid again" <|
            \_ ->
                let
                    spot =
                        spectator |> namesFrame False [] |> twoBuilds |> at (startAt + 60000) |> present |> stageFrame auto8
                in
                Expect.all
                    [ \_ -> shows True "competition-spotlight" spot
                    , \_ -> shows True "spotlight-canvas" spot
                    , \_ -> shows False "presentation-grid" spot
                    , \_ ->
                        spot
                            |> send [ ( "type", Encode.string "stage" ), ( "v", Encode.int 2 ), ( "view", Encode.string "grid" ) ]
                            |> shows True "presentation-grid"
                    ]
                    ()
        , test "auto-rotation by the server clock: the projector's featured seat changes every interval" <|
            \_ ->
                let
                    spot =
                        spectator |> namesFrame False [] |> twoBuilds |> at (startAt + 1000) |> present |> stageFrame auto8

                    featured m =
                        view m
                            |> Query.fromHtml
                            |> Query.find [ Selector.attribute (attr "competition-spotlight") ]
                            |> Query.has [ Selector.attribute (Html.Attributes.attribute "data-seat" (String.fromInt (Maybe.withDefault 0 (spotlightOf m)))) ]
                in
                Expect.all
                    [ \_ -> Expect.equal (Just 2) (spotlightOf spot)
                    , \_ -> Expect.equal (Just 1) (spotlightOf (spot |> at (startAt + 9000)))
                    , \_ -> Expect.equal (Just 2) (spotlightOf (spot |> at (startAt + 17000)))
                    , \_ -> featured (spot |> at (startAt + 9000))
                    , \_ ->
                        view spot
                            |> Query.fromHtml
                            |> Query.find [ Selector.attribute (attr "spotlight-label") ]
                            |> Query.has [ Selector.text "Build 2" ]
                    ]
                    ()
        , test "a pin holds one build and says so" <|
            \_ ->
                let
                    pinned =
                        spectator
                            |> twoBuilds
                            |> at (startAt + 1000)
                            |> present
                            |> stageFrame [ ( "seat", Encode.int 1 ), ( "since", Encode.int startAt ), ( "intervalMs", Encode.int 8000 ) ]
                in
                Expect.all
                    [ \_ -> Expect.equal (Just 1) (spotlightOf (pinned |> at (startAt + 30000)))
                    , \_ ->
                        view pinned
                            |> Query.fromHtml
                            |> Query.find [ Selector.attribute (attr "spotlight-mode") ]
                            |> Query.has [ Selector.attribute (Html.Attributes.attribute "data-pinned" "true") ]
                    ]
                    ()
        , test "the featured build is applied once; a newer model of it waits 10 s" <|
            \_ ->
                let
                    spot =
                        spectator |> twoBuilds |> at (startAt + 1000) |> present |> stageFrame [ ( "seat", Encode.int 1 ), ( "since", Encode.int startAt ), ( "intervalMs", Encode.int 8000 ) ]

                    shownAt m =
                        m.competition |> Maybe.andThen .spotlightShown |> Maybe.map (\sh -> ( sh.seat, sh.modelAt, sh.at ))

                    newer =
                        anonSeat 1 5 [ ( "modelAt", Encode.int (startAt + 5000) ) ]
                in
                Expect.all
                    [ \_ -> Expect.equal (Just ( 1, Just (startAt + 1), startAt + 1000 )) (shownAt spot)
                    , \_ -> Expect.equal (shownAt spot) (shownAt (spot |> at (startAt + 2000)))
                    , \_ -> Expect.equal (shownAt spot) (shownAt (spot |> newer |> at (startAt + 6000)))
                    , \_ -> Expect.equal (Just ( 1, Just (startAt + 5000), startAt + 11000 )) (shownAt (spot |> newer |> at (startAt + 11000)))
                    ]
                    ()
        , test "no spotlight outside presentation, before the start, or before any build" <|
            \_ ->
                Expect.all
                    [ \_ -> shows False "competition-spotlight" (spectator |> twoBuilds |> at (startAt + 1000) |> stageFrame auto8)
                    , \_ -> shows True "presentation-lobby" (spectator |> twoBuilds |> at (startAt - 1000) |> present |> stageFrame auto8)
                    , \_ -> shows True "presentation-grid" (spectator |> seat [] |> at (startAt + 1000) |> present |> stageFrame auto8)
                    ]
                    ()
        , test "the spotlight turns, except with reduced motion" <|
            \_ ->
                let
                    spot m =
                        m |> twoBuilds |> at (startAt + 1000) |> present |> stageFrame auto8

                    camera m =
                        m.studio.viewport.camera

                    turned m =
                        Tuple.first (update (SpotlightSpin 16) m)

                    still =
                        spot { spectator | reducedMotion = True }
                in
                Expect.all
                    [ \_ -> Expect.notEqual (camera (spot spectator)) (camera (turned (spot spectator)))
                    , \_ -> Expect.equal (camera still) (camera (turned still))
                    ]
                    ()
        , test "only the host gets the presentation remote" <|
            \_ ->
                Expect.all
                    [ \_ -> shows True "stage-remote-toggle" host
                    , \_ -> shows False "stage-remote-toggle" spectator
                    , \_ -> shows False "stage-remote" host
                    , \_ -> shows True "stage-remote" (Tuple.first (update ToggleRemote host))
                    , \_ -> shows False "stage-remote" (Tuple.first (update ToggleRemote spectator))
                    ]
                    ()
        , test "on a phone the host header is compact: secondary actions sit in the more menu" <|
            \_ ->
                let
                    phone =
                        { host | windowWidth = 390 } |> namesFrame False [] |> seat [ ( "bytes", Encode.list Encode.int [ 1 ] ) ] |> at (startAt + 1000)

                    menu =
                        Tuple.first (update ToggleMoreActions phone)

                    inHeader testId m n =
                        view m
                            |> Query.fromHtml
                            |> Query.find [ Selector.tag "header" ]
                            |> Query.findAll [ Selector.attribute (attr testId) ]
                            |> Query.count (Expect.equal n)
                in
                Expect.all
                    [ \_ -> inHeader "stage-remote-toggle" phone 1
                    , \_ -> inHeader "end-now" phone 1
                    , \_ -> inHeader "competition-more-toggle" phone 1
                    , \_ -> inHeader "export-mpd" phone 0
                    , \_ -> inHeader "presentation-toggle" phone 0
                    , \_ -> shows False "competition-more-menu" phone
                    , \_ ->
                        view menu
                            |> Query.fromHtml
                            |> Query.find [ Selector.attribute (attr "competition-more-menu") ]
                            |> Query.has
                                [ Selector.attribute (attr "export-mpd")
                                , Selector.attribute (attr "copy-competition-link")
                                , Selector.attribute (attr "presentation-toggle")
                                , Selector.attribute (attr "names-private-hint")
                                ]
                    , \_ -> shows False "competition-more-menu" (Tuple.first (update ToggleRemote menu))
                    , \_ -> shows False "competition-more-toggle" { host | windowWidth = 1280 }
                    , \_ -> inHeader "presentation-toggle" { host | windowWidth = 1280 } 1
                    ]
                    ()
        , test "the remote closes from inside, and announces the featured build" <|
            \_ ->
                let
                    opened =
                        host |> twoBuilds |> at (startAt + 1000) |> update ToggleRemote |> Tuple.first
                in
                Expect.all
                    [ \_ -> shows False "stage-remote" (Tuple.first (update ToggleRemote opened))
                    , \_ ->
                        view opened
                            |> Query.fromHtml
                            |> Query.find [ Selector.attribute (attr "stage-remote-close") ]
                            |> Query.has [ Selector.attribute (Html.Attributes.attribute "aria-label" "Close") ]
                    , \_ ->
                        view opened
                            |> Query.fromHtml
                            |> Query.find [ Selector.attribute (attr "spotlight-current") ]
                            |> Query.has [ Selector.attribute (Html.Attributes.attribute "aria-live" "polite") ]
                    ]
                    ()
        , test "the remote marks the current view and interval, and the names switch" <|
            \_ ->
                host
                    |> namesFrame False []
                    |> twoBuilds
                    |> at (startAt + 1000)
                    |> stageFrame auto8
                    |> update ToggleRemote
                    |> Tuple.first
                    |> view
                    |> Query.fromHtml
                    |> Query.find [ Selector.attribute (attr "stage-remote") ]
                    |> Expect.all
                        [ Query.find [ Selector.attribute (attr "stage-view-spotlight") ]
                            >> Query.has [ Selector.attribute (Html.Attributes.attribute "aria-pressed" "true") ]
                        , Query.find [ Selector.attribute (attr "spotlight-interval-8000") ]
                            >> Query.has [ Selector.attribute (Html.Attributes.attribute "aria-pressed" "true") ]
                        , Query.find [ Selector.attribute (attr "names-toggle") ]
                            >> Query.has [ Selector.attribute (Html.Attributes.attribute "aria-checked" "false") ]
                        , Query.find [ Selector.attribute (attr "spotlight-current") ]
                            >> Query.has [ Selector.text "Build 2" ]
                        ]
        ]


namesTests : Test
namesTests =
    describe "names toggle (phase 2 F2)"
        [ test "hidden: spectators see neutral labels in the grid, inspector, lobby and spotlight" <|
            \_ ->
                let
                    hidden =
                        spectator |> namesFrame False [] |> twoBuilds

                    noName m =
                        view m |> Query.fromHtml |> Query.hasNot [ Selector.text "Veeti" ]
                in
                Expect.all
                    [ \m ->
                        -- Ordered by display number, not by seat (join order).
                        view (at (startAt + 1000) m)
                            |> Query.fromHtml
                            |> Query.findAll [ Selector.attribute (attr "competition-card") ]
                            |> Query.first
                            |> Query.has [ Selector.text "Build 2" ]
                    , \m -> noName (m |> at (startAt - 1000) |> present)
                    , \m ->
                        view (m |> at (startAt - 1000) |> present)
                            |> Query.fromHtml
                            |> Query.find [ Selector.attribute (attr "presentation-lobby") ]
                            |> Query.has [ Selector.text "Build 5", Selector.text "Build 2" ]
                    , \m ->
                        Tuple.first (update (InspectSeat (Just 1)) (at (startAt + 1000) m))
                            |> view
                            |> Query.fromHtml
                            |> Query.find [ Selector.attribute (attr "inspector-participant-pill") ]
                            |> Query.has [ Selector.text "Build 5" ]
                    ]
                    hidden
        , test "turning names off drops the names a spectator holds; on brings them back" <|
            \_ ->
                let
                    named =
                        spectator |> seat [] |> at (startAt + 1000)

                    off =
                        named |> namesFrame False []

                    on =
                        off |> namesFrame True [ ( 3, "Veeti" ) ]

                    cardHas label m =
                        view m
                            |> Query.fromHtml
                            |> Query.find [ Selector.attribute (attr "competition-card") ]
                            |> Query.has [ Selector.text label ]
                in
                Expect.all
                    [ \_ -> cardHas "Veeti #3" named
                    , \_ -> Expect.equal (Just Nothing) (off.competition |> Maybe.andThen (.seats >> Dict.get 3) |> Maybe.map .name)
                    , \_ -> cardHas "Build 3" off
                    , \_ -> cardHas "Veeti #3" on
                    ]
                    ()
        , test "settings with namesShown false hides too (the server sends both)" <|
            \_ ->
                spectator
                    |> seat []
                    |> send
                        [ ( "type", Encode.string "settings" )
                        , ( "now", Encode.int startAt )
                        , ( "settings"
                          , Encode.object
                                [ ( "maxParticipants", Encode.int 2 )
                                , ( "startAt", Encode.int startAt )
                                , ( "endAt", Encode.int endAt )
                                , ( "buildMinutes", Encode.int 15 )
                                , ( "namesShown", Encode.bool False )
                                ]
                          )
                        ]
                    |> .competition
                    |> Maybe.map (\c -> ( c.namesShown, Dict.get 3 c.seats |> Maybe.andThen .name ))
                    |> Expect.equal (Just ( False, Nothing ))
        , test "the host keeps the names, with the neutral label beside them, but presents neutrally" <|
            \_ ->
                let
                    hiddenHost =
                        host |> seat [ ( "anon", Encode.int 7 ), ( "bytes", Encode.list Encode.int [ 1 ] ) ] |> namesFrame False [ ( 3, "Veeti" ) ] |> at (startAt + 1000)
                in
                Expect.all
                    [ \m ->
                        view m
                            |> Query.fromHtml
                            |> Query.find [ Selector.attribute (attr "competition-card") ]
                            |> Query.has [ Selector.text "Veeti #3 (Build 7)" ]
                    , \m -> view (present m) |> Query.fromHtml |> Query.hasNot [ Selector.text "Veeti" ]
                    , \m -> view (present m |> stageFrame auto8) |> Query.fromHtml |> Query.hasNot [ Selector.text "Veeti" ]
                    , \m ->
                        m.competition
                            |> Maybe.map (Competition.exportEntries I18n.En >> List.map .label)
                            |> Expect.equal (Just [ "Build 7" ])
                    ]
                    hiddenHost
        , test "a spectator can't flip the names toggle" <|
            \_ ->
                let
                    m =
                        spectator |> namesFrame False []
                in
                Expect.equal m (Tuple.first (update (SetNamesShown True) m))
        , test "while hidden, grids and exports go by display number, not by seat (join order)" <|
            \_ ->
                let
                    hidden =
                        spectator |> namesFrame False [] |> twoBuilds |> at (startAt + 1000)

                    cardSeats m =
                        view m
                            |> Query.fromHtml
                            |> Query.findAll [ Selector.attribute (attr "competition-card") ]
                            |> Query.index 0
                            |> Query.has [ Selector.attribute (Html.Attributes.attribute "data-seat" "2") ]
                in
                Expect.all
                    [ \_ -> cardSeats hidden
                    , \_ -> cardSeats (present hidden)
                    , \_ ->
                        hidden.competition
                            |> Maybe.map (Competition.exportEntries I18n.En >> List.map (\e -> ( e.seat, e.number, e.label )))
                            |> Expect.equal (Just [ ( 2, 2, "Build 2" ), ( 1, 5, "Build 5" ) ])
                    , \_ ->
                        hidden
                            |> namesFrame True [ ( 1, "Aino" ), ( 2, "Eetu" ) ]
                            |> .competition
                            |> Maybe.map (Competition.exportEntries I18n.En >> List.map (\e -> ( e.seat, e.number, e.label )))
                            |> Expect.equal (Just [ ( 1, 1, "Aino" ), ( 2, 2, "Eetu" ) ])
                    ]
                    ()
        , test "the host's screen says the names are for the host only while hidden" <|
            \_ ->
                Expect.all
                    [ \_ -> shows True "names-private-hint" (host |> namesFrame False [])
                    , \_ -> shows False "names-private-hint" (host |> namesFrame True [])
                    , \_ -> shows False "names-private-hint" (spectator |> namesFrame False [])
                    ]
                    ()
        , test "a participant still sees their own name while names are hidden" <|
            \_ ->
                seated
                    |> namesFrame False []
                    |> view
                    |> Query.fromHtml
                    |> Query.find [ Selector.attribute (attr "competition-own-name") ]
                    |> Query.has [ Selector.text "Aino" ]
        ]
