module GamepadTest exposing (suite)

{-| Unit tests for Xbox / standard gamepad builder controls in Brick Play (`Main`):
dock browsing, tab switching, colour cycling, part insertion, RS orbit, analog
LT/RT zoom, unselected LS brick cycling & category jumps, Y 4-way rotate/tip
chord & reselect, View duplicate & Undo, X delete & Redo, L3 step size cycling,
R3 group lock & FitView, held-stick auto-repeat, Start Help modal, and
read-only viewer safety.
-}

import Expect
import Free.Catalog as FreeCatalog
import Game.Gamepad as Gamepad
import Html.Attributes as Attr
import LDraw.Document as Document
import Main exposing (Flags, Model, Msg(..), helpRows, init, update, view)
import Set
import Studio.Core as Core
import Studio.Step exposing (StepSize(..))
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


freeFlags : Flags
freeFlags =
    { ldrawBase = "/ldraw"
    , ldrawFallbackBase = ""
    , initialHash = ""
    , initialBytes = Nothing
    , supportsPointerEvents = True
    , hintSeen = False
    , coarsePointer = False
    , language = Just "en"
    , testApiEnabled = False
    , baseUrl = Nothing
    , playerName = Nothing
    , reducedMotion = False
    , competition = Nothing
    }


kitFlags : Flags
kitFlags =
    { freeFlags | initialHash = "#parts=3001.dat:14:3,3004.dat:4:2" }


viewerFlags : Flags
viewerFlags =
    { freeFlags | initialHash = "#/watch/ROOM42" }


connectedPad : Gamepad.State
connectedPad =
    let
        empty =
            Gamepad.empty
    in
    { empty | connected = True }


sendPad : Gamepad.State -> Model -> Model
sendPad padState model =
    Tuple.first (update (GamepadUpdated padState) model)


stepPad : Gamepad.State -> Model -> Model
stepPad pressedPad model =
    model
        |> sendPad pressedPad
        |> sendPad connectedPad


suite : Test
suite =
    describe "Brick Play Xbox gamepad builder controls"
        [ test "connects gamepad, renders LB/RB/Start hints & dock cursor outline, switches tabs, cycles colour, and adds free parts" <|
            \_ ->
                let
                    initial =
                        Tuple.first (init freeFlags)
                            |> sendPad connectedPad

                    tabSwitched =
                        stepPad { connectedPad | rb = True } initial

                    tabBack =
                        stepPad { connectedPad | lb = True } tabSwitched

                    cursorMoved =
                        stepPad { connectedPad | dpadRight = True } tabBack

                    colourChanged =
                        stepPad { connectedPad | dpadDown = True } cursorMoved

                    addedFirst =
                        stepPad { connectedPad | a = True } colourChanged

                    addedSecond =
                        stepPad { connectedPad | a = True } addedFirst

                    hint : String -> Selector.Selector
                    hint code =
                        Selector.attribute (Attr.attribute "data-xbox-hint" code)
                in
                Expect.all
                    [ \_ ->
                        Query.fromHtml (view initial)
                            |> Query.has
                                [ hint "LB"
                                , hint "RB"
                                , hint "Start"
                                , Selector.attribute (Attr.attribute "data-gamepad-cursor" "true")
                                ]
                    , \_ -> Expect.equal FreeCatalog.PlatesTab tabSwitched.activeTab
                    , \_ -> Expect.equal FreeCatalog.BricksTab tabBack.activeTab
                    , \_ -> Expect.equal 1 cursorMoved.dockCursor
                    , \_ -> Expect.notEqual initial.paintColour colourChanged.paintColour
                    , \_ -> Expect.equal 2 (List.length (Document.mainPlacements addedSecond.studio.document))
                    ]
                    ()
        , test "Kit mode browses kit items with D-Pad / LB / RB and adds parts with A" <|
            \_ ->
                let
                    kitInitial =
                        Tuple.first (init kitFlags)
                            |> sendPad connectedPad

                    cursorSecond =
                        stepPad { connectedPad | dpadRight = True } kitInitial

                    addedSecondItem =
                        stepPad { connectedPad | a = True } cursorSecond

                    placements =
                        Document.mainPlacements addedSecondItem.studio.document
                in
                Expect.all
                    [ \_ -> Expect.equal 1 cursorSecond.dockCursor
                    , \_ -> Expect.equal 1 (List.length placements)
                    , \_ -> Expect.equal (Just "3004.dat") (List.head placements |> Maybe.map .part)
                    ]
                    ()
        , test "RS orbits camera and unselected LT/RT zoom smoothly while selection suppresses trigger zoom" <|
            \_ ->
                let
                    initial =
                        Tuple.first (init freeFlags)
                            |> sendPad connectedPad

                    orbited =
                        initial
                            |> sendPad { connectedPad | rightX = 0.8, rightY = -0.5 }
                            |> update (Tick 200)
                            |> Tuple.first

                    zoomedIn =
                        initial
                            |> sendPad { connectedPad | rt = 0.9 }
                            |> update (Tick 250)
                            |> Tuple.first

                    zoomedOut =
                        initial
                            |> sendPad { connectedPad | lt = 0.9 }
                            |> update (Tick 250)
                            |> Tuple.first

                    added =
                        stepPad { connectedPad | a = True } initial

                    selectedNoZoom =
                        added
                            |> sendPad { connectedPad | rt = 0.9 }
                            |> update (Tick 250)
                            |> Tuple.first
                in
                Expect.all
                    [ \_ -> Expect.greaterThan 0.01 (abs (orbited.studio.viewport.camera.azimuth - initial.studio.viewport.camera.azimuth))
                    , \_ -> Expect.lessThan initial.studio.viewport.camera.distance zoomedIn.studio.viewport.camera.distance
                    , \_ -> Expect.greaterThan initial.studio.viewport.camera.distance zoomedOut.studio.viewport.camera.distance
                    , \_ -> Expect.within (Expect.Absolute 0.0001) added.studio.viewport.camera.distance selectedNoZoom.studio.viewport.camera.distance
                    ]
                    ()
        , test "Unselected LS cycles bricks & jumps tabs, Y reselects, Y chord does 4-way turn/tip, View duplicates, X deletes/redoes, L3 cycles step, R3 toggles group lock, and Tick auto-repeats" <|
            \_ ->
                let
                    initial =
                        Tuple.first (init freeFlags)
                            |> sendPad connectedPad

                    addedOne =
                        stepPad { connectedPad | a = True } initial

                    duplicated =
                        stepPad { connectedPad | back = True } addedOne

                    deselected =
                        stepPad { connectedPad | b = True } duplicated

                    cycledSelection =
                        stepPad { connectedPad | leftX = -0.8 } deselected

                    reselected =
                        stepPad { connectedPad | y = True } deselected

                    tabJumped =
                        stepPad { connectedPad | leftY = 0.8 } deselected

                    matricesOf m =
                        Document.mainPlacements m.studio.document
                            |> List.map .matrix

                    -- Y tap turns right on release
                    yTapped =
                        stepPad { connectedPad | y = True } addedOne

                    -- Y held + D-Pad Left turns left without extra TurnRight on release
                    yHeldChord =
                        addedOne
                            |> sendPad { connectedPad | y = True }
                            |> sendPad { connectedPad | y = True, dpadLeft = True }

                    yChordReleased =
                        sendPad connectedPad yHeldChord

                    -- Y held + D-Pad Up tips forward
                    yTippedForward =
                        addedOne
                            |> sendPad { connectedPad | y = True }
                            |> sendPad { connectedPad | y = True, dpadUp = True }
                            |> sendPad connectedPad

                    -- X deletes, B with nothing selected does nothing, View undoes when
                    -- unselected, X redoes when unselected
                    deleted =
                        stepPad { connectedPad | x = True } addedOne

                    bOnNothing =
                        stepPad { connectedPad | b = True } deleted

                    undoneDelete =
                        stepPad { connectedPad | back = True } deleted

                    redoneDelete =
                        stepPad { connectedPad | x = True } undoneDelete

                    -- L3 cycles Stud -> HalfStud -> Bit -> Stud
                    stepHalf =
                        stepPad { connectedPad | l3 = True } addedOne

                    stepBit =
                        stepPad { connectedPad | l3 = True } stepHalf

                    stepStud =
                        stepPad { connectedPad | l3 = True } stepBit

                    -- Select both bricks then R3 locks group, R3 again unlocks
                    bothIds =
                        Document.mainPlacements duplicated.studio.document
                            |> List.map .id
                            |> Set.fromList

                    bothSelected =
                        Tuple.first (update (StudioMsg (Core.Select bothIds)) duplicated)

                    groupedByR3 =
                        stepPad { connectedPad | r3 = True } bothSelected

                    ungroupedByR3 =
                        stepPad { connectedPad | r3 = True } groupedByR3

                    -- Held Left Stick auto-repeat nudges further after initial delay
                    firstNudge =
                        sendPad { connectedPad | leftX = 0.9 } addedOne

                    afterInitialWait =
                        List.foldl (\_ m -> Tuple.first (update (Tick 50) m)) firstNudge (List.range 1 8)

                    afterRepeatTick =
                        List.foldl (\_ m -> Tuple.first (update (Tick 50) m)) afterInitialWait (List.range 1 4)
                in
                Expect.all
                    [ \_ -> Expect.equal 2 (List.length (Document.mainPlacements duplicated.studio.document))
                    , \_ -> Expect.equal False (Core.hasSelection deselected.studio)
                    , \_ -> Expect.equal True (Core.hasSelection cycledSelection.studio)
                    , \_ -> Expect.equal duplicated.studio.selection reselected.studio.selection
                    , \_ -> Expect.equal FreeCatalog.PlatesTab tabJumped.activeTab
                    , \_ -> Expect.notEqual (matricesOf addedOne) (matricesOf yTapped)
                    , \_ -> Expect.notEqual (matricesOf addedOne) (matricesOf yHeldChord)
                    , \_ -> Expect.equal (matricesOf yHeldChord) (matricesOf yChordReleased)
                    , \_ -> Expect.notEqual (matricesOf addedOne) (matricesOf yTippedForward)
                    , \_ -> Expect.equal 0 (List.length (Document.mainPlacements deleted.studio.document))
                    , \_ -> Expect.equal deleted.studio.document bOnNothing.studio.document
                    , \_ -> Expect.equal 1 (List.length (Document.mainPlacements undoneDelete.studio.document))
                    , \_ -> Expect.equal 0 (List.length (Document.mainPlacements redoneDelete.studio.document))
                    , \_ -> Expect.equal ( HalfStud, Bit, Stud ) ( stepHalf.stepSize, stepBit.stepSize, stepStud.stepSize )
                    , \_ -> Expect.equal Core.GroupLockLocked (Core.groupLock groupedByR3.studio)
                    , \_ -> Expect.equal 2 (List.length (Document.mainPlacements ungroupedByR3.studio.document))
                    , \_ -> Expect.notEqual (matricesOf firstNudge) (matricesOf afterRepeatTick)
                    ]
                    ()
        , test "Start toggles Help, helpRows includes Xbox section in Fi and En, and viewer mode blocks editing" <|
            \_ ->
                let
                    initial =
                        Tuple.first (init freeFlags)
                            |> sendPad connectedPad

                    openedHelp =
                        stepPad { connectedPad | start = True } initial

                    closedHelp =
                        stepPad { connectedPad | b = True } openedHelp

                    fiModel =
                        Tuple.first (init { freeFlags | language = Just "fi" })

                    viewerInitial =
                        Tuple.first (init viewerFlags)
                            |> sendPad connectedPad

                    viewerAfterEditTry =
                        stepPad { connectedPad | a = True } viewerInitial

                    viewerHelp =
                        stepPad { connectedPad | start = True } viewerInitial
                in
                Expect.all
                    [ \_ -> Expect.equal True openedHelp.helpOpen
                    , \_ -> Expect.equal False closedHelp.helpOpen
                    , \_ -> Expect.equal True (List.member "Controller (Xbox)" (List.map Tuple.first (helpRows initial)))
                    , \_ -> Expect.equal True (List.member "Peliohjain (Xbox)" (List.map Tuple.first (helpRows fiModel)))
                    , \_ -> Expect.equal 0 (List.length (Document.mainPlacements viewerAfterEditTry.studio.document))
                    , \_ -> Expect.equal True viewerHelp.helpOpen
                    ]
                    ()
        ]
