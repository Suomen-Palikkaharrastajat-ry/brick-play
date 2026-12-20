module Competition exposing
    ( Competition, Role(..), Status(..), SeatView
    , init, serverNow, phase, participantLocked
    , mergeSeat, removeSeat, sortedSeats
    , participantUrl
    )

{-| The client state of one competition ("Kisa", see `BuildGame` and
`docs/plans/competition-mode.md`): who this browser is in it, the server's
schedule and clock offset, the participant's seat, and the seats spectators see.

@docs Competition, Role, Status, SeatView
@docs init, serverNow, phase, participantLocked
@docs mergeSeat, removeSeat, sortedSeats
@docs participantUrl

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
