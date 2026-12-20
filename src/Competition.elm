module Competition exposing
    ( Competition, Role(..), Status(..), SeatView
    , init, serverNow, phase, participantLocked
    , mergeSeat, removeSeat, sortedSeats
    , participantUrl
    , extendMinutes, Extend(..), extendState, extendedBy
    , canExport, ExportEntry, exportEntries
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

-}

import BuildGame
import Dict exposing (Dict)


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
-}
type alias SeatView =
    { seat : Int
    , name : String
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


{-| Merge a (possibly partial) seat message: name, online and bricks always
change; the build and the thumbnail only when the message carries them.
-}
mergeSeat : BuildGame.SeatUpdate -> Dict Int SeatView -> Dict Int SeatView
mergeSeat update seats =
    let
        previous =
            Dict.get update.seat seats
                |> Maybe.withDefault
                    { seat = update.seat
                    , name = update.name
                    , online = update.online
                    , bricks = update.bricks
                    , bytes = []
                    , thumbnail = ""
                    , modelAt = Nothing
                    }

        merged =
            { previous
                | name = update.name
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
    allowed && not (List.isEmpty (exportEntries competition))


{-| One seat's final build for the export, labelled as this browser sees it.
-}
type alias ExportEntry =
    { seat : Int
    , label : String
    , bricks : Int
    , bytes : List Int
    , thumbnail : String
    }


{-| The seats with a build, in seat order.
-}
exportEntries : Competition -> List ExportEntry
exportEntries competition =
    sortedSeats competition
        |> List.filter (\s -> not (List.isEmpty s.bytes))
        |> List.map
            (\s ->
                { seat = s.seat
                , label = s.name
                , bricks = s.bricks
                , bytes = s.bytes
                , thumbnail = s.thumbnail
                }
            )
