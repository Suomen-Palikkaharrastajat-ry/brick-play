module CompetitionExportTest exposing (suite)

{-| The competition `.mpd` export (phase 2 F4): one flattened subfile per
seat, the main model placing them on a grid, LDraw-safe file names.
-}

import CompetitionExport
import Expect
import LDraw.Document as Document exposing (Document)
import Link
import Math.Matrix4 as Mat4
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "CompetitionExport"
        [ nameTests
        , mpdTests
        ]


build : List ( Float, Float ) -> List Int
build origins =
    origins
        |> List.foldl
            (\( x, z ) doc ->
                Tuple.first (Document.addPlacement "" { part = "3001.dat", color = 4, matrix = Mat4.makeTranslate3 x 0 z } doc)
            )
            Document.empty
        |> Link.freePayload


grouped : List Int
grouped =
    let
        doc =
            List.foldl
                (\x d -> Tuple.first (Document.addPlacement "" { part = "3003.dat", color = 1, matrix = Mat4.makeTranslate3 x 0 0 } d))
                Document.empty
                [ 0, 40 ]
    in
    Document.groupIntoSubmodel "wing" (List.map .id (Document.placements doc)) doc
        |> Link.freePayload


entries : List CompetitionExport.Entry
entries =
    [ { seat = 1, label = "Aino", bytes = build [ ( 0, 0 ), ( 80, 0 ) ] }
    , { seat = 2, label = "Äijä Öhman", bytes = build [ ( 1000, 1000 ) ] }
    , { seat = 3, label = "Tyhjä", bytes = [] }
    , { seat = 4, label = "Aino", bytes = build [ ( -20, 300 ), ( 20, 300 ) ] }
    , { seat = 5, label = "Ryhmä", bytes = grouped }
    ]


mpd : String
mpd =
    CompetitionExport.toMpd { title = "Palikkakisa K7P2X4Q", room = "K7P2X4Q", entries = entries }


parsed : Document
parsed =
    Document.parse mpd


translation : Mat4.Mat4 -> ( Float, Float )
translation m =
    let
        r =
            Mat4.toRecord m
    in
    ( r.m14, r.m34 )


nameTests : Test
nameTests =
    describe "file names"
        [ test "Finnish letters become ASCII, other runs one underscore" <|
            \_ ->
                Expect.equal [ "aijo_ohman", "anna_liisa", "build", "zoe", "a_b" ]
                    (List.map CompetitionExport.fileLabel [ "Äijö Öhman", "Anna-Liisa!", "😀😀", "Zoë", "a / b" ])
        , test "a subfile name is seat-prefixed and at most 32 characters" <|
            \_ ->
                let
                    name =
                        CompetitionExport.subfileName 7 "Hyvin Pitkä Nimi Joka Ei Mahdu"
                in
                Expect.all
                    [ \n -> Expect.equal True (String.startsWith "07-hyvin_pitka_nimi" n)
                    , \n -> Expect.atMost 32 (String.length n)
                    , \n -> Expect.equal True (String.endsWith ".ldr" n)
                    ]
                    name
        , test "the main model is named after the room" <|
            \_ ->
                Expect.equal "kisa-k7p2x4q.ldr" (CompetitionExport.mainFileName "K7P2X4Q")
        ]


mpdTests : Test
mpdTests =
    describe "toMpd"
        [ test "one 0 FILE per build plus the main model; the empty build is skipped" <|
            \_ ->
                Expect.equal [ "kisa-k7p2x4q.ldr", "01-aino.ldr", "02-aija_ohman.ldr", "04-aino.ldr", "05-ryhma.ldr" ]
                    (List.map .name parsed.submodels)
        , test "same names stay unique by seat" <|
            \_ ->
                String.lines mpd
                    |> List.filter (String.startsWith "0 FILE ")
                    |> List.length
                    |> Expect.equal 5
        , test "headers keep the label as shown and the author" <|
            \_ ->
                Expect.all
                    [ \t -> Expect.equal True (String.contains "0 FILE 02-aija_ohman.ldr\n0 Äijä Öhman\n0 Name: 02-aija_ohman.ldr\n0 Author: Palikkakisa K7P2X4Q" t)
                    , \t -> Expect.equal True (String.startsWith "0 FILE kisa-k7p2x4q.ldr\n0 Palikkakisa K7P2X4Q\n" t)
                    ]
                    mpd
        , test "the main model references every build once" <|
            \_ ->
                Document.mainPlacements parsed
                    |> List.map .part
                    |> Expect.equal [ "01-aino.ldr", "02-aija_ohman.ldr", "04-aino.ldr", "05-ryhma.ldr" ]
        , test "builds are centred on a 2-column grid with step = widest extent + gap" <|
            \_ ->
                -- Widest: seat 4 (40 × 0) vs seat 1 (80) → 80 + 120 = 200.
                Document.mainPlacements parsed
                    |> List.map (.matrix >> translation)
                    |> Expect.equal [ ( -40, 0 ), ( 200 - 1000, -1000 ), ( 0, 200 - 300 ), ( 200 - 20, 200 ) ]
        , test "subfiles are flattened: a grouped build has only parts" <|
            \_ ->
                Document.placementsOf "05-ryhma.ldr" parsed
                    |> List.map (\p -> ( p.part, translation p.matrix ))
                    |> Expect.equal [ ( "3003.dat", ( 0, 0 ) ), ( "3003.dat", ( 40, 0 ) ) ]
        , test "a build keeps its parts and colours" <|
            \_ ->
                Document.placementsOf "01-aino.ldr" parsed
                    |> List.map (\p -> ( p.part, p.color ))
                    |> Expect.equal [ ( "3001.dat", 4 ), ( "3001.dat", 4 ) ]
        , test "a name that reads as an LDraw meta command is written as a comment" <|
            \_ ->
                let
                    tricky =
                        CompetitionExport.toMpd
                            { title = "T"
                            , room = "ABCD"
                            , entries =
                                [ { seat = 1, label = "NOFILE", bytes = build [ ( 0, 0 ) ] }
                                , { seat = 2, label = "FILE x.ldr", bytes = build [ ( 0, 0 ) ] }
                                , { seat = 3, label = "!LDRAW_ORG Part", bytes = build [ ( 0, 0 ) ] }
                                , { seat = 4, label = "name: y", bytes = build [ ( 0, 0 ) ] }
                                ]
                            }
                in
                Expect.all
                    [ \t ->
                        Document.parse t
                            |> .submodels
                            |> List.map (\s -> ( s.name, List.length (Document.placementsOf s.name (Document.parse t)) ))
                            |> Expect.equal [ ( "kisa-abcd.ldr", 4 ), ( "01-nofile.ldr", 1 ), ( "02-file_x_ldr.ldr", 1 ), ( "03-ldraw_org_part.ldr", 1 ), ( "04-name_y.ldr", 1 ) ]
                    , \t -> Expect.equal True (String.contains "\n0 // NOFILE\n" t)
                    , \t -> Expect.equal True (String.contains "\n0 // FILE x.ldr\n" t)
                    , \t -> Expect.equal True (String.contains "\n0 // !LDRAW_ORG Part\n" t)
                    , \t -> Expect.equal True (String.contains "\n0 // name: y\n" t)
                    ]
                    tricky
        , test "no builds still gives a valid main model" <|
            \_ ->
                CompetitionExport.toMpd { title = "T", room = "ABCD", entries = [] }
                    |> Document.parse
                    |> .submodels
                    |> List.map .name
                    |> Expect.equal [ "kisa-abcd.ldr" ]
        ]
