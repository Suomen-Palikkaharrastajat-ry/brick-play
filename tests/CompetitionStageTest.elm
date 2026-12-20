module CompetitionStageTest exposing (suite)

{-| The pure presentation stage (phase 2 F0–F2): decoding `stage` objects, the
spotlight's featured seat from the server clock, prev/next, and the labels
while names are hidden.
-}

import CompetitionStage exposing (Stage, View(..))
import Expect
import I18n exposing (Language(..))
import Json.Decode as Decode
import Json.Encode as Encode
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "CompetitionStage"
        [ decoderTests
        , featuredTests
        , neighbourTests
        , labelTests
        ]


type alias Seat =
    { seat : Int, anon : Maybe Int, bytes : List Int, name : Maybe String }


seatOf : Int -> Int -> List Int -> Seat
seatOf seat anon bytes =
    { seat = seat, anon = Just anon, bytes = bytes, name = Nothing }


{-| Seats 1–4 with display numbers 7, 2, 5, 9; seat 4 has no build yet.
Spotlight order (by anon): 2 (anon 2), 3 (anon 5), 1 (anon 7).
-}
seats : List Seat
seats =
    [ seatOf 1 7 [ 1 ], seatOf 2 2 [ 2 ], seatOf 3 5 [ 3 ], seatOf 4 9 [] ]


auto : Int -> Int -> Stage
auto since interval =
    { v = 1, view = SpotlightView, spotlight = { seat = Nothing, since = since, intervalMs = interval } }


decode : String -> Result Decode.Error Stage
decode =
    Decode.decodeString CompetitionStage.decoder


decoderTests : Test
decoderTests =
    describe "decoder"
        [ test "the server's stage object" <|
            \_ ->
                decode """{"v":4,"view":"spotlight","spotlight":{"seat":3,"since":1234,"intervalMs":8000}}"""
                    |> Expect.equal (Ok { v = 4, view = SpotlightView, spotlight = { seat = Just 3, since = 1234, intervalMs = 8000 } })
        , test "a null seat is auto-rotation" <|
            \_ ->
                decode """{"v":1,"view":"grid","spotlight":{"seat":null,"since":5,"intervalMs":15000}}"""
                    |> Result.map (.spotlight >> .seat)
                    |> Expect.equal (Ok Nothing)
        , test "views this client doesn't know show the grid" <|
            \_ ->
                [ "reveal", "vote", "results", "" ]
                    |> List.map (\v -> decode ("{\"v\":1,\"view\":\"" ++ v ++ "\"}") |> Result.map .view)
                    |> Expect.equal (List.repeat 4 (Ok GridView))
        , test "missing fields fall back to the initial stage" <|
            \_ ->
                decode "{}" |> Expect.equal (Ok CompetitionStage.initial)
        , test "a zero or negative interval falls back to 15 s" <|
            \_ ->
                decode """{"spotlight":{"intervalMs":0}}"""
                    |> Result.map (.spotlight >> .intervalMs)
                    |> Expect.equal (Ok 15000)
        , test "namesShownDecoder reads namesShown, showNames, namesHidden and anonymous" <|
            \_ ->
                [ """{"namesShown":false}""", """{"showNames":true}""", """{"namesHidden":true}""", """{"anonymous":false}""", "{}" ]
                    |> List.map (Decode.decodeString CompetitionStage.namesShownDecoder)
                    |> Expect.equal [ Ok (Just False), Ok (Just True), Ok (Just False), Ok (Just True), Ok Nothing ]
        , test "viewName is the protocol name" <|
            \_ ->
                List.map CompetitionStage.viewName [ GridView, SpotlightView ]
                    |> Expect.equal [ "grid", "spotlight" ]
        , test "the encoded intervals are the server's" <|
            \_ ->
                Encode.encode 0 (Encode.list Encode.int CompetitionStage.intervals)
                    |> Expect.equal "[8000,15000,30000]"
        ]


featuredTests : Test
featuredTests =
    describe "featuredSeat (E2: eligible[floor((now − since) / interval) mod n])"
        [ test "eligible seats have a build and go by display number" <|
            \_ ->
                CompetitionStage.eligible seats
                    |> List.map .seat
                    |> Expect.equal [ 2, 3, 1 ]
        , test "rotation by the server clock" <|
            \_ ->
                [ 0, 7999, 8000, 16000, 24000, 32000, 80000 ]
                    |> List.map (\t -> CompetitionStage.featuredSeat (1000 + t) (auto 1000 8000) seats)
                    |> Expect.equal [ Just 2, Just 2, Just 3, Just 1, Just 2, Just 3, Just 3 ]
        , test "two projectors with the same clock agree" <|
            \_ ->
                CompetitionStage.featuredSeat 123456 (auto 1000 15000) seats
                    |> Expect.equal (CompetitionStage.featuredSeat 123456 (auto 1000 15000) (List.reverse seats))
        , test "a clock before `since` shows the first build" <|
            \_ ->
                CompetitionStage.featuredSeat 0 (auto 5000 8000) seats
                    |> Expect.equal (Just 2)
        , test "a pin holds one seat, even one without a build" <|
            \_ ->
                let
                    pinned =
                        { v = 2, view = SpotlightView, spotlight = { seat = Just 4, since = 0, intervalMs = 8000 } }
                in
                [ 0, 8000, 16000 ]
                    |> List.map (\t -> CompetitionStage.featuredSeat t pinned seats)
                    |> Expect.equal [ Just 4, Just 4, Just 4 ]
        , test "a pinned seat that was removed falls back to rotation" <|
            \_ ->
                CompetitionStage.featuredSeat 0 { v = 2, view = SpotlightView, spotlight = { seat = Just 9, since = 0, intervalMs = 8000 } } seats
                    |> Expect.equal (Just 2)
        , test "nobody has a build yet: nothing featured" <|
            \_ ->
                CompetitionStage.featuredSeat 0 (auto 0 8000) [ seatOf 1 1 [], seatOf 2 2 [] ]
                    |> Expect.equal Nothing
        , test "a seat removed from the rotation moves the others up" <|
            \_ ->
                CompetitionStage.featuredSeat 8000 (auto 0 8000) (List.filter (\s -> s.seat /= 2) seats)
                    |> Expect.equal (Just 1)
        , test "seats without a display number sort by seat number" <|
            \_ ->
                CompetitionStage.eligible [ { seat = 5, anon = Nothing, bytes = [ 1 ] }, { seat = 2, anon = Nothing, bytes = [ 1 ] } ]
                    |> List.map .seat
                    |> Expect.equal [ 2, 5 ]
        ]


neighbourTests : Test
neighbourTests =
    describe "neighbour (remote prev/next)"
        [ test "next and previous wrap around the eligible order" <|
            \_ ->
                [ CompetitionStage.neighbour 1 (Just 2) seats
                , CompetitionStage.neighbour 1 (Just 1) seats
                , CompetitionStage.neighbour -1 (Just 2) seats
                , CompetitionStage.neighbour -1 (Just 3) seats
                ]
                    |> Expect.equal [ Just 3, Just 2, Just 1, Just 2 ]
        , test "from a seat without a build, or nothing, it starts at the first" <|
            \_ ->
                [ CompetitionStage.neighbour 1 (Just 4) seats, CompetitionStage.neighbour -1 Nothing seats ]
                    |> Expect.equal [ Just 2, Just 2 ]
        , test "no builds: nothing to step to" <|
            \_ ->
                CompetitionStage.neighbour 1 (Just 1) [ seatOf 1 1 [] ]
                    |> Expect.equal Nothing
        ]


labelTests : Test
labelTests =
    let
        named =
            { seat = 3, anon = Just 7, bytes = [], name = Just "Aino" }

        hidden =
            { named | name = Nothing }
    in
    describe "labels"
        [ test "the neutral label uses the display number, else the seat" <|
            \_ ->
                [ CompetitionStage.anonLabel Fi named, CompetitionStage.anonLabel En named, CompetitionStage.anonLabel Fi { named | anon = Nothing } ]
                    |> Expect.equal [ "Rakennelma 7", "Build 7", "Rakennelma 3" ]
        , test "public label: the name only while names are shown and known" <|
            \_ ->
                [ CompetitionStage.publicLabel Fi True named
                , CompetitionStage.publicLabel Fi False named
                , CompetitionStage.publicLabel En True hidden
                , CompetitionStage.publicLabel En False hidden
                ]
                    |> Expect.equal [ "Aino", "Rakennelma 7", "Build 7", "Build 7" ]
        ]
