module FreeTest exposing (suite)

{-| Tests for free building and puzzles in Brick Play: which mode a hash picks,
the free dock (colour row, tabs, search, unlimited cards), gluing with the Glue
button and `L`, the locks of a puzzle, and the two share links.
-}

import Expect
import Free.Catalog as FreeCatalog
import Html.Attributes as Attr
import I18n exposing (Language(..))
import Json.Encode as Encode
import LDraw.Connectivity as Connectivity
import LDraw.Document as Document
import LDraw.Writer as Writer
import Link
import Main exposing (Flags, Model, Msg(..), clearable, hashFor, helpRows, init, remainingCount, remainingForItem, shareHash, update, view)
import Set
import Studio.Core as Core
import Studio.HashPayload as HashPayload
import Studio.PartIndex as PartIndex
import Studio.Shortcuts exposing (TurnDirection(..))
import Studio.UrlPayload as UrlPayload
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector
import Url
import Viewport


suite : Test
suite =
    describe "Brick Play free building and puzzles"
        [ modeTests
        , freeDockTests
        , glueTests
        , puzzleLockTests
        , shareTests
        , hashTests
        , helpTests
        ]


userScenarioBytes : List Int
userScenarioBytes =
    [ 66, 70, 1, 12, 3, 13, 115, 117, 98, 109, 111, 100, 101, 108, 49, 46, 108, 100, 114, 4, 51, 48, 51, 57, 4, 51, 48, 48, 51, 3, 16, 0, 0, 0, 4, 0, 1, 0, 0, 0, 0, 40, 71, 39, 1, 0, 1, 1, 0, 40, 143, 1, 19, 1, 13, 115, 117, 98, 109, 111, 100, 101, 108, 49, 46, 108, 100, 114, 0, 0, 2, 0, 2, 2, 0, 0, 24, 0, 2, 2, 0, 0, 47, 0 ]


{-| Flags for a hash, which may start with `#`.
-}
flagsFor : String -> Flags
flagsFor hash =
    let
        initialBytes =
            if hash == "#b/c3Jj5GHmLS5Nys1PSc0x1MtJKWIxNjC2BBIGxswCDAwMLAyMQJJBw12dkYGRkUGjn1GYEVUDAwMTAxMTA4MEmNRnAAA" then
                Just userScenarioBytes

            else
                Nothing
    in
    { ldrawBase = "/ldraw"
    , ldrawFallbackBase = ""
    , initialHash = hash
    , initialBytes = initialBytes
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


{-| Flags for a binary payload.
-}
flagsForBytes : List Int -> Flags
flagsForBytes bytes =
    { ldrawBase = "/ldraw"
    , ldrawFallbackBase = ""
    , initialHash = ""
    , initialBytes = Just bytes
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


{-| The model opened from a hash.
-}
open : String -> Model
open hash =
    Tuple.first (init (flagsFor hash))


{-| The model opened from binary payload bytes.
-}
openBytes : List Int -> Model
openBytes bytes =
    Tuple.first (init (flagsForBytes bytes))


{-| The model with one more free part added (and selected, as a dock tap does).
-}
addFree : String -> Int -> Model -> Model
addFree file colour model =
    Tuple.first (update (AddFreePart { file = file, color = colour, name = file }) model)


{-| The model after a key press, delivered the way the browser's keydown reaches it.
-}
press : String -> Model -> Model
press key model =
    Tuple.first
        (update
            (StudioMsg
                (Core.ViewportMsg
                    (Viewport.KeyPressed
                        { key = key
                        , ctrl = False
                        , meta = False
                        , alt = False
                        , shift = False
                        , repeat = False
                        , targetTag = "BODY"
                        , targetEditable = False
                        , targetRole = ""
                        }
                    )
                )
            )
            model
        )


{-| Ids of the placements, in file order.
-}
placementIds : Model -> List Int
placementIds model =
    Core.getPlacements model.studio |> List.map .id


{-| The glued placement ids.
-}
gluedIds : Model -> List Int
gluedIds model =
    List.filter (\id -> Core.isGlued id model.studio) (placementIds model)


{-| A board with placement 0 glued and 1 free, both 3001 yellow bricks.
-}
gluedBoard : String
gluedBoard =
    String.join "\n"
        [ "0 !PALIKKA GLUED"
        , "1 14 0 0 0 1 0 0 0 1 0 0 0 1 3001.dat"
        , "1 14 40 0 0 1 0 0 0 1 0 0 0 1 3001.dat"
        ]


{-| A free build: a red 2 x 4 glued, three more red 2 x 4s and two yellow ones.
-}
freeBuild : Model
freeBuild =
    open "#free=1"
        |> addFree "3001.dat" 4
        |> update ToggleGlue
        |> Tuple.first
        |> addFree "3001.dat" 4
        |> addFree "3001.dat" 4
        |> addFree "3001.dat" 4
        |> addFree "3001.dat" 14
        |> addFree "3001.dat" 14


{-| A catalogue for the search stub: a 2 x 4, a 12 x 4 that must not match "2 x 4",
and a plate.
-}
catalogue : PartIndex.PartIndex
catalogue =
    { parts =
        [ PartIndex.makePart "3001.dat" "Brick 2 x 4" "Brick" ""
        , PartIndex.makePart "4000.dat" "Brick 12 x 4" "Brick" ""
        , PartIndex.makePart "3024.dat" "Plate 1 x 1" "Plate" ""
        ]
    , categories = []
    }


modeTests : Test
modeTests =
    describe "The mode the hash picks"
        [ test "no hash is free building, with an empty board and no kit" <|
            \_ ->
                let
                    model =
                        open ""
                in
                Expect.all
                    [ \m -> Expect.equal True m.free
                    , \m -> Expect.equal 0 (List.length (Core.getPlacements m.studio))
                    , \m -> Expect.equal 0 (remainingCount m)
                    ]
                    model
        , test "#free=1 is free building, and keeps every part of its board" <|
            \_ ->
                let
                    model =
                        open ("#free=1&model=" ++ Url.percentEncode gluedBoard)
                in
                Expect.all
                    [ \m -> Expect.equal True m.free
                    , \m -> Expect.equal 2 (List.length (Core.getPlacements m.studio))
                    , \m -> Expect.equal [ 0 ] (gluedIds m)
                    ]
                    model
        , test "a hash with a kit and no free=1 is a puzzle, counted from its kit" <|
            \_ ->
                let
                    model =
                        open "#parts=3001.dat:14:2"
                in
                Expect.all
                    [ \m -> Expect.equal False m.free
                    , \m -> Expect.equal 2 (remainingCount m)
                    ]
                    model
        , test "a bare model link is a puzzle with the default kit of 10" <|
            \_ ->
                let
                    model =
                        open ("#model=" ++ Url.percentEncode gluedBoard)
                in
                -- The default kit is 10 yellow bricks; the board's unglued one is counted.
                Expect.all
                    [ \m -> Expect.equal False m.free
                    , \m -> Expect.equal 9 (remainingCount m)
                    ]
                    model
        ]


freeDockTests : Test
freeDockTests =
    describe "The free dock"
        [ test "a card is unlimited: tapping it again adds another part" <|
            \_ ->
                let
                    model =
                        open ""
                            |> addFree "3001.dat" 14
                            |> addFree "3001.dat" 14
                            |> addFree "3001.dat" 14
                            |> addFree "3001.dat" 14
                            |> addFree "3001.dat" 14
                            |> addFree "3001.dat" 14
                in
                Expect.equal 6 (List.length (Core.getPlacements model.studio))
        , test "the Bricks tab is first, with a 2 x 4 card that adds it in the paint colour" <|
            \_ ->
                Query.fromHtml (view (open ""))
                    |> Query.find [ Selector.attribute (Attr.attribute "aria-label" "Add Brick 2 x 4 (Yellow)") ]
                    |> Event.simulate Event.click
                    |> Event.expect (AddFreePart { file = "3001.dat", color = 14, name = "Brick 2 x 4" })
        , test "the colour row sets the colour of the next part" <|
            \_ ->
                let
                    model =
                        Tuple.first (update (SetPaintColour 4) (open ""))
                in
                Query.fromHtml (view model)
                    |> Query.find [ Selector.attribute (Attr.attribute "aria-label" "Add Brick 2 x 4 (Red)") ]
                    |> Event.simulate Event.click
                    |> Event.expect (AddFreePart { file = "3001.dat", color = 4, name = "Brick 2 x 4" })
        , test "picking a colour swatch recolors the selected part" <|
            \_ ->
                let
                    withPart =
                        addFree "3001.dat" 14 (open "")

                    recolored =
                        Tuple.first (update (SetPaintColour 4) withPart)
                in
                Expect.all
                    [ \m -> Expect.equal [ 4 ] (List.map .color (Core.getPlacements m.studio))
                    , \m -> Expect.equal 4 m.paintColour
                    ]
                    recolored
        , test "undo restores original colour after recoloring" <|
            \_ ->
                let
                    withPart =
                        addFree "3001.dat" 14 (open "")

                    recolored =
                        Tuple.first (update (SetPaintColour 4) withPart)

                    undone =
                        Tuple.first (update Undo recolored)
                in
                Expect.equal [ 14 ] (List.map .color (Core.getPlacements undone.studio))
        , test "picking a colour swatch recolors all parts in a selected group and undo restores their colours" <|
            \_ ->
                let
                    withTwo =
                        open ""
                            |> addFree "3001.dat" 14
                            |> addFree "3001.dat" 4

                    allSelected =
                        { withTwo | studio = Core.selectAll withTwo.studio }

                    grouped =
                        Tuple.first (update Group allSelected)

                    recolored =
                        Tuple.first (update (SetPaintColour 1) grouped)

                    undone =
                        Tuple.first (update Undo recolored)

                    ungrouped =
                        Tuple.first (update Ungroup recolored)
                in
                Expect.all
                    [ \_ -> Expect.equal [ 1, 1, 1 ] (List.map .color (Core.getPlacements recolored.studio))
                    , \_ -> Expect.equal [ 16, 14, 4 ] (List.map .color (Core.getPlacements undone.studio))
                    , \_ -> Expect.equal [ 1, 1 ] (List.map .color (Core.getPlacements ungrouped.studio))
                    ]
                    ()
        , test "glued parts are protected from recoloring when picking a colour swatch" <|
            \_ ->
                let
                    withPart =
                        addFree "3001.dat" 14 (open "")

                    glued =
                        Tuple.first (update ToggleGlue withPart)

                    attemptRecolor =
                        Tuple.first (update (SetPaintColour 4) glued)
                in
                Expect.all
                    [ \m -> Expect.equal [ 14 ] (List.map .color (Core.getPlacements m.studio))
                    , \m -> Expect.equal 4 m.paintColour
                    ]
                    attemptRecolor
        , test "clicking a colour swatch button emits SetPaintColour with that colour code" <|
            \_ ->
                let
                    model =
                        addFree "3001.dat" 14 (open "")
                in
                Query.fromHtml (view model)
                    |> Query.find [ Selector.attribute (Attr.attribute "aria-label" "Red") ]
                    |> Event.simulate Event.click
                    |> Event.expect (SetPaintColour 4)
        , test "exactly one colour swatch is pressed, the paint colour" <|
            \_ ->
                Query.fromHtml (view (open ""))
                    |> Query.find [ Selector.class "palette-scroll-y" ]
                    |> Query.findAll [ Selector.attribute (Attr.attribute "aria-pressed" "true") ]
                    |> Query.count (Expect.equal 1)
        , test "the Plates tab lists plates" <|
            \_ ->
                let
                    model =
                        Tuple.first (update (SetFreeTab FreeCatalog.PlatesTab) (open ""))
                in
                Query.fromHtml (view model)
                    |> Query.has [ Selector.attribute (Attr.attribute "aria-label" "Add Plate 1 x 1 (Yellow)") ]
        , test "the eight tabs are Bricks, Plates, Slopes, Tiles, SNOT, Microscale, Technic and Vehicles" <|
            \_ ->
                Query.fromHtml (view (open ""))
                    |> Query.findAll [ Selector.attribute (Attr.attribute "role" "tab") ]
                    |> Query.count (Expect.equal 8)
        , test "the Microscale tab lists microscale parts" <|
            \_ ->
                let
                    model =
                        Tuple.first (update (SetFreeTab FreeCatalog.MicroscaleTab) (open ""))
                in
                Expect.all
                    [ \_ -> Query.fromHtml (view model) |> Query.has [ Selector.attribute (Attr.attribute "aria-label" "Add Arch 1 x 3 (Yellow)") ]
                    , \_ -> Query.fromHtml (view model) |> Query.has [ Selector.attribute (Attr.attribute "aria-label" "Add Bar 3L (Yellow)") ]
                    , \_ -> Query.fromHtml (view model) |> Query.hasNot [ Selector.attribute (Attr.attribute "aria-label" "Add Plant Flower (Yellow)") ]
                    ]
                    ()
        , test "the Slopes tab lists inverted and curved slopes" <|
            \_ ->
                let
                    model =
                        Tuple.first (update (SetFreeTab FreeCatalog.SlopesTab) (open ""))
                in
                Expect.all
                    [ \_ ->
                        Query.fromHtml (view model)
                            |> Query.has [ Selector.attribute (Attr.attribute "aria-label" "Add Slope Brick 45 2 x 1 Inverted with Inner Stopper Ring (Yellow)") ]
                    , \_ -> Query.fromHtml (view model) |> Query.has [ Selector.attribute (Attr.attribute "aria-label" "Add Slope Brick Curved 4 x 1 (Yellow)") ]
                    ]
                    ()
        , test "every dock entry has a hand-made connectivity entry" <|
            \_ ->
                FreeCatalog.tabs
                    |> List.concatMap FreeCatalog.entriesFor
                    |> List.filter (\e -> Connectivity.knownCatalogPart e.file == Nothing)
                    |> List.map .file
                    |> Expect.equal []
        , test "the window glass 60601/60602 stays out of the dock" <|
            \_ ->
                FreeCatalog.tabs
                    |> List.concatMap FreeCatalog.entriesFor
                    |> List.filter (\e -> List.member e.file [ "60601.dat", "60602.dat" ])
                    |> Expect.equal []
        , test "the Tiles tab lists tiles and the Slopes tab no longer does" <|
            \_ ->
                let
                    tiles =
                        Tuple.first (update (SetFreeTab FreeCatalog.TilesTab) (open ""))

                    slopes =
                        Tuple.first (update (SetFreeTab FreeCatalog.SlopesTab) (open ""))
                in
                Expect.all
                    [ \_ -> Query.fromHtml (view tiles) |> Query.has [ Selector.attribute (Attr.attribute "aria-label" "Add Tile 1 x 2 (Yellow)") ]
                    , \_ -> Query.fromHtml (view slopes) |> Query.hasNot [ Selector.attribute (Attr.attribute "aria-label" "Add Tile 1 x 2 (Yellow)") ]
                    , \_ -> Query.fromHtml (view slopes) |> Query.has [ Selector.attribute (Attr.attribute "aria-label" "Add Slope 45° 2 x 2 (Yellow)") ]
                    ]
                    ()
        , test "the Vehicles tab lists vehicle parts" <|
            \_ ->
                let
                    model =
                        Tuple.first (update (SetFreeTab FreeCatalog.VehiclesTab) (open ""))
                in
                Query.fromHtml (view model)
                    |> Query.has [ Selector.attribute (Attr.attribute "aria-label" "Add Plate 2 x 2 with 2 Wheel Pins (Yellow)") ]
        , test "the Brackets & SNOT tab lists SNOT bricks and brackets" <|
            \_ ->
                let
                    model =
                        Tuple.first (update (SetFreeTab FreeCatalog.BracketsTab) (open ""))
                in
                Query.fromHtml (view model)
                    |> Query.has [ Selector.attribute (Attr.attribute "aria-label" "Add Brick 1 x 1 with Stud on 1 Side (Yellow)") ]
        , test "a search waits for the part library while it loads" <|
            \_ ->
                let
                    model =
                        Tuple.first (update (SearchInput "2 x 4") (open ""))
                in
                Query.fromHtml (view model)
                    |> Query.has [ Selector.text "Loading the part library…" ]
        , test "a search over the loaded library lists its matches, and only them" <|
            \_ ->
                let
                    model =
                        open ""
                            |> update (SearchLoaded (Ok catalogue))
                            |> Tuple.first
                            |> update (SearchInput "2 x 4")
                            |> Tuple.first
                in
                Expect.all
                    [ \_ ->
                        Query.fromHtml (view model)
                            |> Query.has [ Selector.attribute (Attr.attribute "aria-label" "Add Brick 2 x 4 (Yellow)") ]
                    , \_ ->
                        Query.fromHtml (view model)
                            |> Query.hasNot [ Selector.attribute (Attr.attribute "aria-label" "Add Brick 12 x 4 (Yellow)") ]
                    ]
                    ()
        , test "a search with no match says so" <|
            \_ ->
                let
                    model =
                        open ""
                            |> update (SearchLoaded (Ok catalogue))
                            |> Tuple.first
                            |> update (SearchInput "zebra")
                            |> Tuple.first
                in
                Query.fromHtml (view model)
                    |> Query.has [ Selector.text "No parts match \"zebra\"." ]
        , test "a blank search keeps the tab's cards" <|
            \_ ->
                let
                    model =
                        open ""
                            |> update (SearchLoaded (Ok catalogue))
                            |> Tuple.first
                            |> update (SearchInput "   ")
                            |> Tuple.first
                in
                Query.fromHtml (view model)
                    |> Query.has [ Selector.attribute (Attr.attribute "aria-label" "Add Brick 1 x 1 (Yellow)") ]
        , test "pressing the search box leaves its focus alone, while dock buttons keep focus on the canvas" <|
            \_ ->
                let
                    mouseDownOn tag =
                        Event.custom "mousedown"
                            (Encode.object [ ( "target", Encode.object [ ( "tagName", Encode.string tag ) ] ) ])

                    rendered =
                        Query.fromHtml (view (open ""))
                in
                Expect.all
                    [ \_ ->
                        rendered
                            |> Query.find [ Selector.id "play-part-search" ]
                            |> Event.simulate (mouseDownOn "INPUT")
                            |> Event.toResult
                            |> Expect.err
                    , \_ ->
                        rendered
                            |> Query.find [ Selector.attribute (Attr.attribute "aria-label" "Add Brick 2 x 4 (Yellow)") ]
                            |> Event.simulate (mouseDownOn "BUTTON")
                            |> Event.expect NoOp
                    ]
                    ()
        ]


glueTests : Test
glueTests =
    describe "Glue"
        [ test "the Glue button glues the selection, and a second press unglues it" <|
            \_ ->
                let
                    glued =
                        addFree "3001.dat" 14 (open "")
                            |> update ToggleGlue
                            |> Tuple.first

                    unglued =
                        update ToggleGlue glued |> Tuple.first
                in
                Expect.equal ( [ True, False ], True, False )
                    ( [ Core.selectionGlued glued.studio, Core.selectionGlued unglued.studio ]
                    , List.all (\id -> Core.isGlued id glued.studio) (placementIds glued)
                    , List.any (\id -> Core.isGlued id unglued.studio) (placementIds unglued)
                    )
        , test "gluing is one undo step" <|
            \_ ->
                let
                    glued =
                        addFree "3001.dat" 14 (open "")
                            |> update ToggleGlue
                            |> Tuple.first

                    undone =
                        update Undo glued |> Tuple.first
                in
                Expect.all
                    [ \_ -> Expect.equal [ 0 ] (gluedIds glued)
                    , \_ -> Expect.equal [] (gluedIds undone)
                    , \_ -> Expect.equal 1 (List.length (placementIds undone))
                    ]
                    ()
        , test "L glues and unglues the selection, as the Glue button does" <|
            \_ ->
                let
                    glued =
                        addFree "3001.dat" 14 (open "") |> press "l"

                    unglued =
                        press "l" glued
                in
                Expect.equal ( [ 0 ], [] ) ( gluedIds glued, gluedIds unglued )
        , test "the ring says Glued for a glued selection, and its move buttons are off" <|
            \_ ->
                let
                    model =
                        addFree "3001.dat" 14 (open "") |> press "l" |> (\m -> Tuple.first (update (OpenRing 0) m))

                    view_ =
                        Query.fromHtml (view model)
                in
                Expect.all
                    [ \_ -> view_ |> Query.find [ Selector.attribute (Attr.attribute "aria-label" "Glued") ] |> Query.has [ Selector.attribute (Attr.attribute "aria-pressed" "true") ]
                    , \_ -> view_ |> Query.find [ Selector.attribute (Attr.attribute "aria-label" "Turn left") ] |> Query.has [ Selector.disabled True ]
                    , \_ -> view_ |> Query.find [ Selector.attribute (Attr.attribute "aria-label" "Delete") ] |> Query.has [ Selector.disabled True ]
                    ]
                    ()
        , test "a glued part does not turn with the ring or the keys" <|
            \_ ->
                let
                    glued =
                        addFree "3001.dat" 14 (open "") |> press "l"

                    turned =
                        update (TurnSelection TurnLeft) glued |> Tuple.first

                    nudged =
                        press "ArrowLeft" glued

                    before =
                        Writer.writeDocument glued.studio.document
                in
                Expect.all
                    [ \_ -> Expect.equal before (Writer.writeDocument turned.studio.document)
                    , \_ -> Expect.equal before (Writer.writeDocument nudged.studio.document)
                    ]
                    ()
        , test "a glued part stays where it is when a new part is added beside it" <|
            \_ ->
                let
                    model =
                        open "#free=1"
                            |> addFree "3001.dat" 14
                            |> press "l"
                            |> addFree "3001.dat" 14
                in
                Expect.equal [ 0 ] (gluedIds model)
        , test "unlocking lock unlocks all selected bricks whether they are part of a group or not" <|
            \_ ->
                let
                    -- Add two bricks, lock the first, group them together, then add a third brick and lock it too.
                    withGroupAndStandalone =
                        open "#free=1"
                            |> addFree "3001.dat" 14
                            |> update ToggleGlue
                            |> Tuple.first
                            |> addFree "3001.dat" 4
                            |> (\m -> { m | studio = Core.selectAll m.studio })
                            |> update Group
                            |> Tuple.first
                            |> addFree "3003.dat" 1
                            |> update ToggleGlue
                            |> Tuple.first

                    allSelected =
                        { withGroupAndStandalone | studio = Core.selectAll withGroupAndStandalone.studio }

                    unlocked =
                        update ToggleGlue allSelected |> Tuple.first

                    undone =
                        update Undo unlocked |> Tuple.first
                in
                Expect.all
                    [ \_ -> Expect.equal True (Core.selectionGlued allSelected.studio)
                    , \_ -> Expect.equal False (Core.selectionGlued unlocked.studio)
                    , \_ -> Expect.equal [] (gluedIds unlocked)
                    , \_ -> Expect.equal (gluedIds allSelected) (gluedIds undone)
                    ]
                    ()
        ]


puzzleLockTests : Test
puzzleLockTests =
    describe "Puzzles lock their glued parts"
        [ test "a puzzle has no Glue button and L does nothing" <|
            \_ ->
                let
                    model =
                        open ("#model=" ++ Url.percentEncode gluedBoard ++ "&parts=3001.dat:14:5")
                            |> press "l"
                in
                Expect.all
                    [ \_ -> Expect.equal [ 0 ] (gluedIds model)
                    , \_ -> Query.fromHtml (view model) |> Query.hasNot [ Selector.attribute (Attr.attribute "aria-label" "Glue") ]
                    , \_ -> Query.fromHtml (view model) |> Query.hasNot [ Selector.attribute (Attr.attribute "aria-label" "Glued") ]
                    ]
                    ()
        , test "a glued part's colour does not change in a puzzle" <|
            \_ ->
                let
                    model =
                        open ("#model=" ++ Url.percentEncode gluedBoard ++ "&parts=3001.dat:14:5")
                            |> update (StudioMsg (Core.Select (Set.fromList [ 0 ])))
                            |> Tuple.first
                            |> update (StudioMsg (Core.SetColorSelection 1))
                            |> Tuple.first
                in
                Expect.equal [ 14, 14 ] (List.map .color (Core.getPlacements model.studio))
        , test "a glued part's colour does not change in free building either" <|
            \_ ->
                let
                    model =
                        open ("#free=1&model=" ++ Url.percentEncode gluedBoard)
                            |> update (StudioMsg (Core.Select (Set.fromList [ 0 ])))
                            |> Tuple.first
                            |> update (StudioMsg (Core.SetColorSelection 1))
                            |> Tuple.first
                in
                Expect.equal [ 14, 14 ] (List.map .color (Core.getPlacements model.studio))
        , test "an unglued part's colour still changes" <|
            \_ ->
                let
                    model =
                        open ("#model=" ++ Url.percentEncode gluedBoard ++ "&parts=3001.dat:14:5")
                            |> update (StudioMsg (Core.Select (Set.fromList [ 1 ])))
                            |> Tuple.first
                            |> update (StudioMsg (Core.SetColorSelection 1))
                            |> Tuple.first
                in
                Expect.equal [ 14, 1 ] (List.map .color (Core.getPlacements model.studio))
        ]


shareTests : Test
shareTests =
    let
        menuOpen model =
            Tuple.first (update ToggleMenu model)
    in
    describe "Share links"
        [ test "a free build shares a parts set: glued parts stay, the rest are counts grouped and summed" <|
            \_ ->
                case HashPayload.decodeBytes (shareHash freeBuild) of
                    Just payload ->
                        Expect.all
                            [ \_ -> Expect.equal HashPayload.Puzzle payload.mode
                            , \_ -> Expect.equal (Just [ { part = "3001.dat", color = 4, count = 3 }, { part = "3001.dat", color = 14, count = 2 } ]) payload.kit
                            , \_ -> Expect.equal 1 (List.length (Document.placements payload.document))
                            , \_ -> Expect.equal 1 (Set.size (Document.gluedIds payload.document))
                            ]
                            ()

                    Nothing ->
                        Expect.fail "Failed to decode shareHash payload"
        , test "the shared free build opens as a parts set: glued part locked, kit counted without it" <|
            \_ ->
                let
                    puzzle =
                        openBytes (shareHash freeBuild)
                in
                Expect.all
                    [ \m -> Expect.equal False m.free
                    , \m -> Expect.equal 3 (remainingForItem m { part = "3001.dat", color = 4, count = 3 })
                    , \m -> Expect.equal 2 (remainingForItem m { part = "3001.dat", color = 14, count = 2 })
                    , \m -> Expect.equal 1 (List.length (gluedIds m))
                    ]
                    puzzle
        , test "Link.setShareHash (Share parts set from a set) keeps glued parts on the board and puts all unglued parts back in the limited catalog" <|
            \_ ->
                let
                    kit =
                        { part = "3001.dat", color = 14, count = 5 }

                    board =
                        open ("#model=" ++ Url.percentEncode gluedBoard ++ "&parts=3001.dat:14:5")
                            |> update (AddPart kit)
                            |> Tuple.first

                    reopened =
                        openBytes (Link.setShareHash board.studio.document board.inventory)
                in
                Expect.all
                    [ \m -> Expect.equal False m.free
                    , \m -> Expect.equal 5 (remainingForItem m kit)
                    , \m -> Expect.equal 1 (List.length (placementIds m))
                    , \m -> Expect.equal [ 0 ] (gluedIds m)
                    ]
                    reopened
        , test "Link.partialSetHash keeps the whole state of a partially built set: glued, placed unglued and remaining counts" <|
            \_ ->
                let
                    kit =
                        { part = "3001.dat", color = 14, count = 5 }

                    board =
                        open ("#model=" ++ Url.percentEncode gluedBoard ++ "&parts=3001.dat:14:5")
                            |> update (AddPart kit)
                            |> Tuple.first

                    reopened =
                        openBytes (Link.partialSetHash board.studio.document board.inventory)

                    summary m =
                        ( remainingForItem m kit, List.length (placementIds m), gluedIds m )
                in
                Expect.equal (summary board) (summary reopened)
        , test "Link.editableHash preserves glued and unglued parts, opens in editable mode, and offers all 3 share options" <|
            \_ ->
                let
                    reopened =
                        openBytes (Link.editableHash freeBuild.studio.document)

                    renderedMenu =
                        Query.fromHtml (view (menuOpen reopened))

                    ( modalOpen, _ ) =
                        update OpenShareModal reopened

                    renderedModal =
                        Query.fromHtml (view modalOpen)
                in
                Expect.all
                    [ \m -> Expect.equal True m.free
                    , \m -> Expect.equal 6 (List.length (placementIds m))
                    , \m -> Expect.equal [ 0 ] (gluedIds m)
                    , \_ -> Query.fromHtml (view reopened) |> Query.has [ Selector.attribute (Attr.attribute "aria-label" "Share...") ]
                    , \_ -> renderedModal |> Query.has [ Selector.attribute (Attr.attribute "data-testid" "share-kind-free") ]
                    , \_ -> renderedModal |> Query.has [ Selector.attribute (Attr.attribute "data-testid" "share-kind-parts") ]
                    , \_ -> renderedModal |> Query.has [ Selector.attribute (Attr.attribute "data-testid" "share-kind-fixed") ]
                    ]
                    reopened
        , test "an opened parts set offers only Share parts set" <|
            \_ ->
                let
                    setModel =
                        openBytes (Link.freeShareHash freeBuild.studio.document)

                    renderedMenu =
                        Query.fromHtml (view (menuOpen setModel))

                    ( modalOpen, _ ) =
                        update OpenShareModal setModel

                    renderedModal =
                        Query.fromHtml (view modalOpen)
                in
                Expect.all
                    [ \_ -> Query.fromHtml (view setModel) |> Query.has [ Selector.attribute (Attr.attribute "aria-label" "Share...") ]
                    , \_ -> renderedModal |> Query.hasNot [ Selector.attribute (Attr.attribute "data-testid" "share-kind-free") ]
                    , \_ -> renderedModal |> Query.has [ Selector.attribute (Attr.attribute "data-testid" "share-kind-parts") ]
                    , \_ -> renderedModal |> Query.has [ Selector.attribute (Attr.attribute "data-testid" "share-kind-fixed") ]
                    ]
                    ()
        , test "Link.fixedModelHash glues all parts, clears the kit, hides the catalog dock, and offers only Share fixed model" <|
            \_ ->
                let
                    fixedModel =
                        openBytes (Link.fixedModelHash freeBuild.studio.document)

                    rendered =
                        Query.fromHtml (view fixedModel)

                    renderedMenu =
                        Query.fromHtml (view (menuOpen fixedModel))

                    ( modalOpen, _ ) =
                        update OpenShareModal fixedModel

                    renderedModal =
                        Query.fromHtml (view modalOpen)

                    narrowFixed =
                        Tuple.first (update (WindowResized 375 667) fixedModel)
                in
                Expect.all
                    [ \m -> Expect.equal False m.free
                    , \m -> Expect.equal [] m.inventory
                    , \m -> Expect.equal 6 (List.length (placementIds m))
                    , \m -> Expect.equal (placementIds m) (gluedIds m)
                    , \_ -> rendered |> Query.hasNot [ Selector.attribute (Attr.attribute "data-testid" "part-dock") ]
                    , \_ -> rendered |> Query.hasNot [ Selector.attribute (Attr.attribute "aria-label" "Kit") ]
                    , \_ -> rendered |> Query.hasNot [ Selector.attribute (Attr.attribute "aria-label" "Parts") ]
                    , \_ -> Query.fromHtml (view fixedModel) |> Query.has [ Selector.attribute (Attr.attribute "aria-label" "Share...") ]
                    , \_ -> renderedModal |> Query.hasNot [ Selector.attribute (Attr.attribute "data-testid" "share-kind-free") ]
                    , \_ -> renderedModal |> Query.hasNot [ Selector.attribute (Attr.attribute "data-testid" "share-kind-parts") ]
                    , \_ -> renderedModal |> Query.has [ Selector.attribute (Attr.attribute "data-testid" "share-kind-fixed") ]
                    , \_ ->
                        Query.fromHtml (view narrowFixed)
                            |> Query.hasNot [ Selector.attribute (Attr.attribute "aria-label" "Camera controls") ]
                    , \_ ->
                        Query.fromHtml (view narrowFixed)
                            |> Query.has [ Selector.attribute (Attr.attribute "aria-label" "Camera") ]
                    ]
                    fixedModel
        , test "a text hash with empty parts= opens as a fixed model with all parts glued and no catalog" <|
            \_ ->
                let
                    fixedText =
                        open ("#model=" ++ Url.percentEncode gluedBoard ++ "&parts=")
                in
                Expect.all
                    [ \m -> Expect.equal False m.free
                    , \m -> Expect.equal [] m.inventory
                    , \m -> Expect.equal 2 (List.length (placementIds m))
                    , \m -> Expect.equal [ 0, 1 ] (gluedIds m)
                    ]
                    fixedText
        , test "sharing a model with a glued group keeps constituent parts in submodel on board and puts only loose parts into kit" <|
            \_ ->
                let
                    userHash =
                        "#b/c3Jj5GHmLS5Nys1PSc0x1MtJKWIxNjC2BBIGxswCDAwMLAyMQJJBw12dkYGRkUGjn1GYEVUDAwMTAxMTA4MEmNRnAAA"

                    model =
                        open userHash

                    sharedBytes =
                        shareHash model
                in
                case HashPayload.decodeBytes sharedBytes of
                    Just payload ->
                        let
                            openedShared =
                                openBytes sharedBytes

                            black3039 =
                                { part = "3039.dat", color = 0, count = 1 }

                            red3003 =
                                { part = "3003.dat", color = 4, count = 0 }
                        in
                        Expect.all
                            -- Sharing as parts set leaves red 3003 bricks placed, grouped and locked in submodel1.ldr
                            [ \_ -> Expect.equal (Just [ black3039 ]) payload.kit
                            , \_ -> Expect.equal [ "main.ldr", "submodel1.ldr" ] (List.map .name payload.document.submodels)
                            , \_ -> Expect.equal 1 (List.length (Document.mainPlacements payload.document))
                            , \_ -> Expect.equal 2 (List.length (Document.placementsOf "submodel1.ldr" payload.document))
                            , \_ -> Expect.equal True (Document.isPlacementGlued 0 payload.document)
                            , \_ -> Expect.equal True (Document.isPlacementGlued 1 payload.document)
                            , \_ -> Expect.equal True (Document.isPlacementGlued 2 payload.document)

                            -- Opening shared URL shows 1/1 for black 3039, 0 for red 3003, and clearable == False
                            , \_ -> Expect.equal False openedShared.free
                            , \_ -> Expect.equal 1 (remainingForItem openedShared black3039)
                            , \_ -> Expect.equal 0 (remainingForItem openedShared red3003)
                            , \_ -> Expect.equal False (clearable openedShared)
                            ]
                            ()

                    Nothing ->
                        Expect.fail "Failed to decode sharedBytes"
        , test "sharing a model with an unglued group puts its leaf parts into kit and prunes the submodel" <|
            \_ ->
                let
                    mpd =
                        String.join "\n"
                            [ "0 FILE main.ldr"
                            , "0 !PALIKKA GLUED"
                            , "1 4 0 0 0 1 0 0 0 1 0 0 0 1 3003.dat"
                            , "1 16 100 0 0 1 0 0 0 1 0 0 0 1 unglued_group.ldr"
                            , "0 FILE unglued_group.ldr"
                            , "1 2 0 0 0 1 0 0 0 1 0 0 0 1 3001.dat"
                            , "1 2 40 0 0 1 0 0 0 1 0 0 0 1 3001.dat"
                            , ""
                            ]

                    doc =
                        Document.parse mpd

                    sharedBytes =
                        Link.freeSharePayload doc
                in
                case HashPayload.decodeBytes sharedBytes of
                    Just payload ->
                        let
                            opened =
                                openBytes sharedBytes

                            green3001 =
                                { part = "3001.dat", color = 2, count = 2 }
                        in
                        Expect.all
                            -- Kit gets the 2 leaf parts, and submodel is pruned
                            [ \_ -> Expect.equal (Just [ green3001 ]) payload.kit
                            , \_ -> Expect.equal False (Document.isMultiFile payload.document)
                            , \_ -> Expect.equal Nothing (Document.submodelByName "unglued_group.ldr" payload.document)
                            , \_ -> Expect.equal 1 (List.length (Document.placements payload.document))

                            -- Opened puzzle
                            , \_ -> Expect.equal False opened.free
                            , \_ -> Expect.equal 2 (remainingForItem opened green3001)
                            , \_ -> Expect.equal False (clearable opened)
                            ]
                            ()

                    Nothing ->
                        Expect.fail "Failed to decode sharedBytes"
        , test "a puzzle's glued parts do not count against its kit" <|
            \_ ->
                let
                    model =
                        open ("#model=" ++ Url.percentEncode gluedBoard ++ "&parts=3001.dat:14:5")
                in
                Expect.equal 4 (remainingCount model)
        , test "#free=1 reload keeps free building and every part, glued ones too" <|
            \_ ->
                let
                    reopened =
                        openBytes (Link.freeHash freeBuild.studio.document)
                in
                Expect.all
                    [ \m -> Expect.equal True m.free
                    , \m -> Expect.equal 6 (List.length (placementIds m))
                    , \m -> Expect.equal [ 0 ] (gluedIds m)
                    ]
                    reopened
        , test "Clear in free building removes everything, glued parts included" <|
            \_ ->
                let
                    cleared =
                        update Clear freeBuild |> Tuple.first
                in
                Expect.equal 0 (List.length (placementIds cleared))
        , test "Clear in a puzzle keeps the glued parts and puts the rest back in the kit" <|
            \_ ->
                let
                    kit =
                        { part = "3001.dat", color = 14, count = 5 }

                    model =
                        open ("#model=" ++ Url.percentEncode gluedBoard ++ "&parts=3001.dat:14:5")
                            |> update (AddPart kit)
                            |> Tuple.first
                            |> update (AddPart kit)
                            |> Tuple.first

                    cleared =
                        update Clear model |> Tuple.first
                in
                Expect.all
                    [ \_ -> Expect.equal [ 0 ] (gluedIds cleared)
                    , \_ -> Expect.equal 1 (List.length (placementIds cleared))
                    , \_ -> Expect.equal 5 (remainingForItem cleared kit)
                    ]
                    ()
        ]


{-| The hash an update writes (`hashFor`, what `updateApp` sends to the address
bar), with the model the update reached.
-}
written : Msg -> Model -> ( Maybe (List Int), Model )
written msg before =
    let
        after =
            Tuple.first (update msg before)
    in
    ( hashFor before after, after )


{-| Asserts a free-building update wrote the hash of the board it reached, and
that the hash opens to a board with as many parts.
-}
expectFreeHash : ( Maybe (List Int), Model ) -> Expect.Expectation
expectFreeHash ( result, model ) =
    case result of
        Nothing ->
            Expect.fail "the update wrote no hash"

        Just hash ->
            Expect.all
                [ \h -> Expect.equal (Link.freeHash model.studio.document) h
                , \h -> Expect.equal (List.length (placementIds model)) (List.length (placementIds (openBytes h)))
                ]
                hash


hashTests : Test
hashTests =
    let
        twoBricks =
            addFree "3001.dat" 4 (open "")
                |> addFree "3001.dat" 14
    in
    describe "The address bar follows every edit"
        [ test "an add writes the board" <|
            \_ ->
                written (AddFreePart { file = "3001.dat", color = 4, name = "3001.dat" }) (open "")
                    |> expectFreeHash
        , test "a second add writes both bricks, not only the first" <|
            \_ ->
                written (AddFreePart { file = "3001.dat", color = 14, name = "3001.dat" }) (addFree "3001.dat" 4 (open ""))
                    |> expectFreeHash
        , test "a move writes the moved board" <|
            \_ ->
                written RaiseSelection twoBricks
                    |> expectFreeHash
        , test "a turn writes the turned board" <|
            \_ ->
                written (TurnSelection TurnLeft) twoBricks
                    |> expectFreeHash
        , test "a delete writes the board without the part" <|
            \_ ->
                written Delete twoBricks
                    |> expectFreeHash
        , test "the Glue button writes the glued board" <|
            \_ ->
                written ToggleGlue twoBricks
                    |> expectFreeHash
        , test "the L key writes the glued board" <|
            \_ ->
                let
                    after =
                        press "l" twoBricks
                in
                expectFreeHash ( hashFor twoBricks after, after )
        , test "Clear writes the empty board" <|
            \_ ->
                written Clear twoBricks
                    |> expectFreeHash
        , test "undo and redo write the board they reach" <|
            \_ ->
                let
                    ( undoHash, undone ) =
                        written Undo twoBricks
                in
                Expect.all
                    [ \_ -> expectFreeHash ( undoHash, undone )
                    , \_ -> expectFreeHash (written Redo undone)
                    ]
                    ()
        , test "a puzzle writes its model and kit" <|
            \_ ->
                let
                    kit =
                        { part = "3001.dat", color = 14, count = 2 }

                    ( hash, model ) =
                        written (AddPart kit) (open "#parts=3001.dat:14:2")
                in
                Expect.equal (Just (Link.puzzleHash model.studio.document model.inventory)) hash
        ]


helpTests : Test
helpTests =
    let
        rowKeys model =
            helpRows model
                |> List.concatMap Tuple.second
                |> List.map Tuple.first
    in
    describe "The shortcut list"
        [ test "free building lists L for Glue" <|
            \_ ->
                List.member "L  (ring: Glue)" (rowKeys (open ""))
                    |> Expect.equal True
        , test "a puzzle does not list L" <|
            \_ ->
                List.member "L  (ring: Glue)" (rowKeys (open "#parts=3001.dat:14:2"))
                    |> Expect.equal False
        , test "a fixed model omits the Dock section from the shortcut list" <|
            \_ ->
                helpRows (openBytes (Link.fixedModelHash freeBuild.studio.document))
                    |> List.map Tuple.first
                    |> List.member "Dock"
                    |> Expect.equal False
        , test "on coarsePointer (touch device), helpRows lists touch controls instead of keyboard shortcuts" <|
            \_ ->
                let
                    baseFlags =
                        flagsFor ""

                    touchModel =
                        Tuple.first (init { baseFlags | coarsePointer = True })

                    keys =
                        rowKeys touchModel
                in
                Expect.all
                    [ \_ -> Expect.equal True (List.member "Double-tap a part" keys)
                    , \_ -> Expect.equal True (List.member "Ring: Glue" keys)
                    , \_ -> Expect.equal False (List.member "L  (ring: Glue)" keys)
                    , \_ -> Expect.equal False (List.member "Ctrl + Z" keys)
                    ]
                    ()
        , test "on a narrow mobile viewport, help dialog shows Touch controls title and touch rows" <|
            \_ ->
                let
                    narrowHelp =
                        open ""
                            |> update (WindowResized 375 667)
                            |> Tuple.first
                            |> update ToggleHelp
                            |> Tuple.first
                in
                Query.fromHtml (view narrowHelp)
                    |> Expect.all
                        [ Query.has [ Selector.text "Touch controls" ]
                        , Query.has [ Selector.text "Double-tap a part" ]
                        , Query.hasNot [ Selector.text "Ctrl + Z" ]
                        , Query.has [ Selector.text "Privacy" ]
                        , Query.has [ Selector.text "7 days" ]
                        , Query.has [ Selector.text "2 hours" ]
                        , Query.has [ Selector.text "15 min" ]
                        , Query.has [ Selector.text "Cloudflare" ]
                        ]
        , test "help dialog renders Finnish Privacy section with Cloudflare retention facts" <|
            \_ ->
                let
                    fiHelp =
                        open ""
                            |> update (SetLanguage Fi)
                            |> Tuple.first
                            |> update ToggleHelp
                            |> Tuple.first
                in
                Query.fromHtml (view fiHelp)
                    |> Expect.all
                        [ Query.has [ Selector.text "Tietosuoja" ]
                        , Query.has [ Selector.text "7 päivän" ]
                        , Query.has [ Selector.text "2 tunnin" ]
                        , Query.has [ Selector.text "15 min" ]
                        , Query.has [ Selector.text "Cloudflaren" ]
                        ]
        , test "help dialog backdrop closes the help dialog on click" <|
            \_ ->
                let
                    opened =
                        open ""
                            |> update ToggleHelp
                            |> Tuple.first
                in
                Query.fromHtml (view opened)
                    |> Query.find [ Selector.attribute (Attr.attribute "data-testid" "help-backdrop") ]
                    |> Event.simulate Event.click
                    |> Event.expect ToggleHelp
        ]
