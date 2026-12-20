module Competition exposing
    ( Competition, Role(..), Status(..), SeatView
    , init, serverNow, phase, participantLocked
    , mergeSeat, removeSeat, sortedSeats
    , participantUrl
    , extendMinutes, Extend(..), extendState, extendedBy
    , canExport, ExportEntry, exportEntries
    , applyNames, seatLabel, gridLabel, featured, isHost
    , neutralLabels, displaySeats
    )

{-| The client state of one competition ("Kisa", see `BuildGame` and
`docs/plans/competition-mode.md`): who this browser is in it, the server's
schedule and clock offset, the participant's seat, and the seats spectators see.

@docs Competition, Role, Status, SeatView
@docs init, serverNow, phase, participantLocked
@docs mergeSeat, removeSeat, sortedSeats
@docs participantUrl
@docs extendMinutes, Extend, extendState, extendedBy
@docs canExport, ExportEntry, exportEntries
@docs applyNames, seatLabel, gridLabel, featured, isHost
@docs neutralLabels, displaySeats

-}

import BuildGame
import CompetitionStage exposing (Stage)
import Dict exposing (Dict)
import I18n exposing (Language)


{-| A participant builds; a spectator watches the grid; a host is a spectator
the server accepted the host key of.
-}
type Role
    = Participant
    | Spectator
    | Host


{-| Where this browser stands: still connecting, asked for a name, seated (a
participant) or watching (a spectator), or turned away.
-}
type Status
    = Connecting
    | NeedName
    | Seated
    | Watching
    | Full
    | Ended
    | Kicked
    | NotFound
    | Replaced


{-| A participant as spectators see it. `bytes` is the last accepted build.
`name` is `Nothing` while the host hides names from this browser; `anon` is the
display number of the neutral label.
-}
type alias SeatView =
    { seat : Int
    , name : Maybe String
    , anon : Maybe Int
    , online : Bool
    , bricks : Int
    , bytes : List Int
    , thumbnail : String
    , modelAt : Maybe Int
    }


{-| One competition.
-}
type alias Competition =
    { room : String
    , role : Role
    , kind : Maybe BuildGame.Kind
    , schedule : Maybe BuildGame.Schedule
    , clockOffset : Int
    , conn : String
    , seat : Maybe Int
    , name : String
    , status : Status
    , seats : Dict Int SeatView
    , counts : Maybe BuildGame.Counts
    , nameDraft : String
    , presentation : Bool
    , inspected : Maybe Int
    , confirmKick : Maybe Int
    , sawBuilding : Bool
    , finalSent : Bool
    , saved : Bool
    , stage : Stage
    , namesShown : Bool
    , spotlightShown : Maybe { seat : Int, modelAt : Maybe Int, at : Int }
    , spotlightFit : Bool
    , remoteOpen : Bool
    , moreOpen : Bool
    , hostKeyMissing : Bool
    }


{-| A competition just opened from its route.
-}
init : String -> Role -> String -> Competition
init room role nameDraft =
    { room = room
    , role = role
    , kind = Nothing
    , schedule = Nothing
    , clockOffset = 0
    , conn = "connecting"
    , seat = Nothing
    , name = ""
    , status = Connecting
    , seats = Dict.empty
    , counts = Nothing
    , nameDraft = nameDraft
    , presentation = False
    , inspected = Nothing
    , confirmKick = Nothing
    , sawBuilding = False
    , finalSent = False
    , saved = True
    , stage = CompetitionStage.initial
    , namesShown = False
    , spotlightShown = Nothing
    , spotlightFit = False
    , remoteOpen = False
    , moreOpen = False
    , hostKeyMissing = False
    }


{-| The server's time for a local time.
-}
serverNow : Int -> Competition -> Int
serverNow localNow competition =
    localNow + competition.clockOffset


{-| The phase at a local time, by the server's clock (`Nothing` before the
schedule or the clock is known).
-}
phase : Int -> Competition -> Maybe BuildGame.Phase
phase localNow competition =
    if localNow <= 0 then
        Nothing

    else
        Maybe.map (BuildGame.phaseOf (serverNow localNow competition)) competition.schedule


{-| A participant may build only while seated and in the building phase.
-}
participantLocked : Int -> Competition -> Bool
participantLocked localNow competition =
    case ( competition.role, competition.status, phase localNow competition ) of
        ( Participant, Seated, Just (BuildGame.Building _) ) ->
            False

        ( Participant, _, _ ) ->
            True

        _ ->
            False


{-| Merge a (possibly partial) seat message: online and bricks always change;
the name, the display number, the build and the thumbnail only when the message
carries them (a hidden name never arrives, see `applyNames`).
-}
mergeSeat : BuildGame.SeatUpdate -> Dict Int SeatView -> Dict Int SeatView
mergeSeat update seats =
    let
        previous =
            Dict.get update.seat seats
                |> Maybe.withDefault
                    { seat = update.seat
                    , name = Nothing
                    , anon = Nothing
                    , online = update.online
                    , bricks = update.bricks
                    , bytes = []
                    , thumbnail = ""
                    , modelAt = Nothing
                    }

        merged =
            { previous
                | name =
                    case update.name of
                        Just _ ->
                            update.name

                        Nothing ->
                            previous.name
                , anon =
                    case update.anon of
                        Just _ ->
                            update.anon

                        Nothing ->
                            previous.anon
                , online = update.online
                , bricks = update.bricks
                , bytes = Maybe.withDefault previous.bytes update.bytes
                , modelAt =
                    case update.bytes of
                        Just _ ->
                            update.modelAt

                        Nothing ->
                            previous.modelAt
                , thumbnail = Maybe.withDefault previous.thumbnail update.thumb
            }
    in
    Dict.insert update.seat merged seats


{-| Drop a kicked seat.
-}
removeSeat : Int -> Dict Int SeatView -> Dict Int SeatView
removeSeat =
    Dict.remove


{-| Seats in seat order.
-}
sortedSeats : Competition -> List SeatView
sortedSeats competition =
    Dict.values competition.seats


{-| The participant link for a base URL.
-}
participantUrl : String -> Competition -> String
participantUrl baseUrl competition =
    (case String.split "#" baseUrl of
        first :: _ ->
            first

        [] ->
            baseUrl
    )
        ++ "#/game/"
        ++ competition.room



-- ── Host "+5 min" (phase 2 F5) ────────────────────────────────────────────────


{-| How many minutes the host's "+5 min" button adds (`extend`).
-}
extendMinutes : Int
extendMinutes =
    5


{-| The host's "+5 min" button: hidden (not the host, or not building),
shown, or shown disabled because the building time would pass the
120-minute cap (`BuildGame.maxBuildMinutes`).
-}
type Extend
    = ExtendHidden
    | ExtendEnabled
    | ExtendAtLimit


{-| The "+5 min" button at a local time.
-}
extendState : Int -> Competition -> Extend
extendState localNow competition =
    case ( competition.role, phase localNow competition, competition.schedule ) of
        ( Host, Just (BuildGame.Building _), Just schedule ) ->
            if schedule.buildMinutes + extendMinutes > BuildGame.maxBuildMinutes then
                ExtendAtLimit

            else
                ExtendEnabled

        _ ->
            ExtendHidden


{-| The minutes a new schedule added to the building time, when it is an
`extend` (same start, more minutes, still building at the server's `now`):
everyone gets the "+5 min" toast.
-}
extendedBy : BuildGame.Schedule -> Int -> Competition -> Maybe Int
extendedBy next serverTime competition =
    case competition.schedule of
        Just previous ->
            if
                next.startAt
                    == previous.startAt
                    && next.buildMinutes
                    > previous.buildMinutes
                    && next.endAt
                    > previous.endAt
                    && BuildGame.isBuilding serverTime next
            then
                Just (next.buildMinutes - previous.buildMinutes)

            else
                Nothing

        Nothing ->
            Nothing



-- ── Export (phase 2 F4) ───────────────────────────────────────────────────────


{-| The export buttons: the host at any time, spectators after the end, and
only when some seat has a build.
-}
canExport : Int -> Competition -> Bool
canExport localNow competition =
    let
        allowed =
            case competition.role of
                Host ->
                    True

                Spectator ->
                    phase localNow competition == Just BuildGame.Finished

                Participant ->
                    False
    in
    allowed && List.any (\s -> not (List.isEmpty s.bytes)) (sortedSeats competition)


{-| One seat's final build for the export, labelled as this browser sees it.
-}
type alias ExportEntry =
    { seat : Int
    , number : Int
    , label : String
    , bricks : Int
    , bytes : List Int
    , thumbnail : String
    }


{-| The seats with a build, labelled as the names toggle says (the neutral
label while names are hidden, also on the host's device). In seat order while
names are shown; in display-number order, numbered by it, while hidden.
-}
exportEntries : Language -> Competition -> List ExportEntry
exportEntries lang competition =
    let
        withBuilds =
            sortedSeats competition
                |> List.filter (\s -> not (List.isEmpty s.bytes))

        -- While names are hidden the seat number would tell the join order:
        -- number (and order) the builds by their display number instead,
        -- when the server sent one for every build (so they stay unique).
        byAnon =
            not competition.namesShown && List.all (\s -> s.anon /= Nothing) withBuilds

        numberOf s =
            if byAnon then
                Maybe.withDefault s.seat s.anon

            else
                s.seat
    in
    withBuilds
        |> List.sortBy numberOf
        |> List.map
            (\s ->
                { seat = s.seat
                , number = numberOf s
                , label = seatLabel lang competition s
                , bricks = s.bricks
                , bytes = s.bytes
                , thumbnail = s.thumbnail
                }
            )



-- ── Names toggle and stage (phase 2 F0–F2) ────────────────────────────────────


{-| The host of this competition (the server accepted the host key).
-}
isHost : Competition -> Bool
isHost competition =
    competition.role == Host


{-| Apply the names toggle (when the message says it) and any names the server
released. Hiding the names drops every name a non-host holds, so nothing stale
stays on a projected screen; the host keeps them. A participant's own name
(`name`) is never touched.
-}
applyNames : Maybe Bool -> List { seat : Int, name : String } -> Competition -> Competition
applyNames shown names competition =
    let
        nowShown =
            Maybe.withDefault competition.namesShown shown

        cleared =
            if not nowShown && competition.role /= Host then
                Dict.map (\_ s -> { s | name = Nothing }) competition.seats

            else
                competition.seats

        named =
            List.foldl
                (\n acc -> Dict.update n.seat (Maybe.map (\s -> { s | name = Just n.name })) acc)
                cleared
                names
    in
    { competition | namesShown = nowShown, seats = named }


{-| A seat's label wherever more than the host may see it: presentation (also
on the host's own device), the inspector, export, and every non-host screen.
-}
seatLabel : Language -> Competition -> SeatView -> String
seatLabel lang competition seat =
    CompetitionStage.publicLabel lang competition.namesShown seat


{-| A card's title in the (non-presentation) grid: the host sees every name,
with the neutral label while names are hidden from others ("Aino #3
(Rakennelma 7)"); everyone else sees what `seatLabel` shows, with the seat
number after a name.
-}
gridLabel : Language -> Competition -> SeatView -> String
gridLabel lang competition seat =
    let
        numbered name =
            name ++ " #" ++ String.fromInt seat.seat
    in
    case ( competition.role == Host && not competition.presentation, seat.name ) of
        ( True, Just name ) ->
            if competition.namesShown then
                numbered name

            else
                numbered name ++ " (" ++ CompetitionStage.anonLabel lang seat ++ ")"

        _ ->
            case ( competition.namesShown, seat.name ) of
                ( True, Just name ) ->
                    numbered name

                _ ->
                    CompetitionStage.anonLabel lang seat


{-| Whether this browser shows the neutral "Build N" labels: names are hidden,
and this is not the host's own working grid (the host's presentation is
neutral too).
-}
neutralLabels : Competition -> Bool
neutralLabels competition =
    not competition.namesShown && not (competition.role == Host && not competition.presentation)


{-| The seats in the order a grid shows them: by seat while names are visible,
by display number while the labels are neutral (the seat number follows the
join order, which could tell who is behind a "Build N").
-}
displaySeats : Competition -> List SeatView
displaySeats competition =
    if neutralLabels competition then
        List.sortBy (\s -> ( Maybe.withDefault s.seat s.anon, s.seat )) (sortedSeats competition)

    else
        sortedSeats competition


{-| The seat the spotlight features at a local time (pinned, or the
auto-rotation by the server's clock).
-}
featured : Int -> Competition -> Maybe Int
featured localNow competition =
    CompetitionStage.featuredSeat (serverNow localNow competition) competition.stage (sortedSeats competition)
