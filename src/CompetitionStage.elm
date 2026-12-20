module CompetitionStage exposing
    ( Stage, View(..), Spotlight
    , initial, decoder, namesShownDecoder
    , intervals, defaultInterval, viewName
    , featuredSeat, eligible, neighbour
    , anonLabel, publicLabel
    )

{-| The presentation stage of a competition (phase 2 F0/F1, see
`docs/plans/competition-phase2.md` §E1–E2): what the host puts on the projector.
The server keeps one stage per room and broadcasts it to every socket; the
spectator link in presentation mode follows it.

The spotlight is never ticked by the server: with no pinned seat, the featured
build is `eligible[floor((serverNow − since) / intervalMs) mod n]`, so every
projector shows the same build at the same time.

Names (F2) are a host toggle. While they are hidden the server omits them for
everyone but the host, and every public place shows the neutral
"Rakennelma {n}" / "Build {n}" label.

@docs Stage, View, Spotlight
@docs initial, decoder, namesShownDecoder
@docs intervals, defaultInterval, viewName
@docs featuredSeat, eligible, neighbour
@docs anonLabel, publicLabel

-}

import I18n exposing (Language(..))
import Json.Decode as Decode exposing (Decoder)


{-| What the projector shows: every build in a grid, or one build large.
-}
type View
    = GridView
    | SpotlightView


{-| The spotlight: a pinned `seat`, or auto-rotation (`Nothing`) every
`intervalMs` counted from `since` (server time).
-}
type alias Spotlight =
    { seat : Maybe Int
    , since : Int
    , intervalMs : Int
    }


{-| The stage: `v` grows with every change.
-}
type alias Stage =
    { v : Int
    , view : View
    , spotlight : Spotlight
    }


{-| The stage before the server sent one: the grid, auto-rotation every 15 s.
-}
initial : Stage
initial =
    { v = 0
    , view = GridView
    , spotlight = { seat = Nothing, since = 0, intervalMs = defaultInterval }
    }


{-| The auto-rotation intervals the host can pick (milliseconds).
-}
intervals : List Int
intervals =
    [ 8000, 15000, 30000 ]


{-| The interval a new competition starts with.
-}
defaultInterval : Int
defaultInterval =
    15000


{-| The protocol name of a view (`stage_set.view`).
-}
viewName : View -> String
viewName view =
    case view of
        GridView ->
            "grid"

        SpotlightView ->
            "spotlight"


{-| Decode a `stage` object. Views this client doesn't know (reveal, vote,
results from a newer server) show the grid.
-}
decoder : Decoder Stage
decoder =
    Decode.map3 Stage
        (optionalField "v" Decode.int |> Decode.map (Maybe.withDefault 0))
        (optionalField "view" Decode.string
            |> Decode.map
                (\v ->
                    if v == Just "spotlight" then
                        SpotlightView

                    else
                        GridView
                )
        )
        (optionalField "spotlight" spotlightDecoder |> Decode.map (Maybe.withDefault initial.spotlight))


spotlightDecoder : Decoder Spotlight
spotlightDecoder =
    Decode.map3 Spotlight
        (optionalField "seat" Decode.int)
        (optionalField "since" Decode.int |> Decode.map (Maybe.withDefault 0))
        (optionalField "intervalMs" Decode.int
            |> Decode.map
                (\ms ->
                    case ms of
                        Just n ->
                            if n > 0 then
                                n

                            else
                                defaultInterval

                        Nothing ->
                            defaultInterval
                )
        )


{-| Whether an object says the names are shown: `namesShown` or `showNames`
(true = shown), or `anonymous` / `namesHidden` (true = hidden). `Nothing`
when it says neither.
-}
namesShownDecoder : Decoder (Maybe Bool)
namesShownDecoder =
    Decode.oneOf
        [ Decode.field "namesShown" Decode.bool |> Decode.map Just
        , Decode.field "showNames" Decode.bool |> Decode.map Just
        , Decode.field "namesHidden" Decode.bool |> Decode.map (not >> Just)
        , Decode.field "anonymous" Decode.bool |> Decode.map (not >> Just)
        , Decode.succeed Nothing
        ]


optionalField : String -> Decoder a -> Decoder (Maybe a)
optionalField name inner =
    Decode.maybe (Decode.field name (Decode.nullable inner))
        |> Decode.map (Maybe.andThen identity)



-- ── Spotlight ─────────────────────────────────────────────────────────────────


{-| The seats the spotlight rotates through: those with a build, by display
number (`anon`, then seat).
-}
eligible : List { a | seat : Int, anon : Maybe Int, bytes : List Int } -> List { a | seat : Int, anon : Maybe Int, bytes : List Int }
eligible seats =
    seats
        |> List.filter (\s -> not (List.isEmpty s.bytes))
        |> List.sortBy (\s -> ( Maybe.withDefault s.seat s.anon, s.seat ))


{-| The featured seat at server time `now`: the pinned seat while it is still
there, else the auto-rotation over `eligible` seats. `Nothing` when nobody has
a build yet.
-}
featuredSeat : Int -> Stage -> List { a | seat : Int, anon : Maybe Int, bytes : List Int } -> Maybe Int
featuredSeat now stage seats =
    let
        pinned =
            stage.spotlight.seat
                |> Maybe.andThen
                    (\seat ->
                        if List.any (\s -> s.seat == seat) seats then
                            Just seat

                        else
                            Nothing
                    )
    in
    case pinned of
        Just seat ->
            Just seat

        Nothing ->
            let
                order =
                    List.map .seat (eligible seats)

                n =
                    List.length order

                slot =
                    max 0 (now - stage.spotlight.since) // max 1 stage.spotlight.intervalMs
            in
            if n == 0 then
                Nothing

            else
                order |> List.drop (modBy n slot) |> List.head


{-| The eligible seat before (`-1`) or after (`+1`) `current`, wrapping; the
first one when `current` is not eligible.
-}
neighbour : Int -> Maybe Int -> List { a | seat : Int, anon : Maybe Int, bytes : List Int } -> Maybe Int
neighbour direction current seats =
    let
        order =
            List.map .seat (eligible seats)

        n =
            List.length order

        indexed =
            List.indexedMap Tuple.pair order

        at =
            current
                |> Maybe.andThen (\seat -> indexed |> List.filter (\( _, s ) -> s == seat) |> List.head)
                |> Maybe.map Tuple.first
    in
    if n == 0 then
        Nothing

    else
        case at of
            Just i ->
                order |> List.drop (modBy n (i + direction)) |> List.head

            Nothing ->
                List.head order



-- ── Labels ────────────────────────────────────────────────────────────────────


{-| The neutral label of a seat: "Rakennelma 7" / "Build 7" by its display
number (the seat number when the server sent none).
-}
anonLabel : Language -> { a | seat : Int, anon : Maybe Int } -> String
anonLabel lang seat =
    (case lang of
        Fi ->
            "Rakennelma "

        En ->
            "Build "
    )
        ++ String.fromInt (Maybe.withDefault seat.seat seat.anon)


{-| A seat's label wherever anyone but the host may see it (presentation,
non-host grids, export): the name only while names are shown and known, else
the neutral label.
-}
publicLabel : Language -> Bool -> { a | seat : Int, anon : Maybe Int, name : Maybe String } -> String
publicLabel lang namesShown seat =
    case ( namesShown, seat.name ) of
        ( True, Just name ) ->
            name

        _ ->
            anonLabel lang seat
