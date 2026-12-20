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
                    (Just { seat = 3, name = "Veeti", online = False, bricks = 2, bytes = [ 2 ], thumbnail = "data:image/webp;base64,AA", modelAt = Nothing })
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
                    presenting m =
                        m |> at (startAt + 60000) |> update TogglePresentation |> Tuple.first
                in
                Expect.all
                    [ \_ -> shows True "extend-time" (presenting host)
                    , \_ -> shows False "extend-time" (presenting spectator)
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
                    |> Maybe.map Competition.exportEntries
                    |> Expect.equal
                        (Just [ { seat = 3, label = "Veeti", bricks = 2, bytes = [ 1, 2 ], thumbnail = "data:image/webp;base64,AA" } ])
        ]


attr : String -> Html.Attribute msg
attr =
    Html.Attributes.attribute "data-testid"
