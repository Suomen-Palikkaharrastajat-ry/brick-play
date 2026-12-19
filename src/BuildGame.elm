module BuildGame exposing
    ( Settings, Phase(..)
    , defaultSettings, encode, decode, fromHash
    , endAt, phase, isBuilding
    , clampMaxParticipants, clampBuildMinutes
    , startAtFromClock, clockText, formatCountdown
    )

{-| Timed building game shared from the share dialog.

The host opens a grid (`#/grid/ROOM/SETTINGS`) and hands out a participant
link (`#/game/ROOM/SETTINGS/b/PAYLOAD`). Both carry the same settings segment,
`<maxParticipants>.<startEpochSeconds>.<buildMinutes>`, so the host can turn
away extra participants and everyone counts down to the same start and end.

@docs Settings, Phase
@docs defaultSettings, encode, decode, fromHash
@docs endAt, phase, isBuilding
@docs clampMaxParticipants, clampBuildMinutes
@docs startAtFromClock, clockText, formatCountdown

-}

import Time


{-| Room settings for a game: seat limit, start time (epoch milliseconds,
whole seconds) and building time in minutes.
-}
type alias Settings =
    { maxParticipants : Int
    , startAt : Int
    , buildMinutes : Int
    }


{-| Where a game is at a given moment: waiting with the milliseconds until
start, building with the milliseconds left, or finished.
-}
type Phase
    = Waiting Int
    | Building Int
    | Finished


{-| Settings the share dialog starts from (start time filled in later).
-}
defaultSettings : Settings
defaultSettings =
    { maxParticipants = 10
    , startAt = 0
    , buildMinutes = 15
    }


{-| Keep the seat limit within 1–99.
-}
clampMaxParticipants : Int -> Int
clampMaxParticipants =
    clamp 1 99


{-| Keep the building time within 1–240 minutes.
-}
clampBuildMinutes : Int -> Int
clampBuildMinutes =
    clamp 1 240


{-| The URL segment for the settings, `max.startSeconds.minutes`.
-}
encode : Settings -> String
encode settings =
    String.join "."
        [ String.fromInt settings.maxParticipants
        , String.fromInt (settings.startAt // 1000)
        , String.fromInt settings.buildMinutes
        ]


{-| Read a settings segment written by `encode`.
-}
decode : String -> Maybe Settings
decode segment =
    case List.map String.toInt (String.split "." segment) of
        [ Just maxP, Just startSec, Just minutes ] ->
            if maxP >= 1 && startSec >= 0 && minutes >= 1 then
                Just
                    { maxParticipants = clampMaxParticipants maxP
                    , startAt = startSec * 1000
                    , buildMinutes = clampBuildMinutes minutes
                    }

            else
                Nothing

        _ ->
            Nothing


{-| Settings from a `#/game/ROOM/SETTINGS/...` or `#/grid/ROOM/SETTINGS` hash.
-}
fromHash : String -> Maybe Settings
fromHash hash =
    let
        fragment =
            case String.split "#" hash of
                _ :: after :: _ ->
                    after

                _ ->
                    hash

        parts =
            String.split "/" (String.trim fragment)
                |> List.filter (not << String.isEmpty)
    in
    case parts of
        route :: _ :: segment :: _ ->
            if route == "game" || route == "grid" then
                decode segment

            else
                Nothing

        _ ->
            Nothing


{-| When building time runs out (epoch milliseconds).
-}
endAt : Settings -> Int
endAt settings =
    settings.startAt + settings.buildMinutes * 60000


{-| The phase at `now` (epoch milliseconds).
-}
phase : Int -> Settings -> Phase
phase now settings =
    if now < settings.startAt then
        Waiting (settings.startAt - now)

    else if now < endAt settings then
        Building (endAt settings - now)

    else
        Finished


{-| True while participants may build.
-}
isBuilding : Int -> Settings -> Bool
isBuilding now settings =
    case phase now settings of
        Building _ ->
            True

        _ ->
            False


{-| Epoch milliseconds for a local `HH:MM` clock time, the next time that
clock time comes at or after `now` (a minute of slack keeps "now" today).
An empty or malformed time means `now`.
-}
startAtFromClock : Time.Zone -> Int -> String -> Int
startAtFromClock zone now hhmm =
    case List.map String.toInt (String.split ":" (String.trim hhmm)) of
        [ Just h, Just m ] ->
            if h >= 0 && h < 24 && m >= 0 && m < 60 then
                let
                    posix =
                        Time.millisToPosix now

                    sinceMidnight =
                        ((Time.toHour zone posix * 60 + Time.toMinute zone posix) * 60 + Time.toSecond zone posix)
                            * 1000
                            + Time.toMillis zone posix

                    candidate =
                        now - sinceMidnight + (h * 60 + m) * 60000
                in
                if candidate < now - 60000 then
                    candidate + 24 * 60 * 60000

                else
                    candidate

            else
                now

        _ ->
            now


{-| Local `HH:MM` for epoch milliseconds.
-}
clockText : Time.Zone -> Int -> String
clockText zone millis =
    let
        posix =
            Time.millisToPosix millis
    in
    pad2 (Time.toHour zone posix) ++ ":" ++ pad2 (Time.toMinute zone posix)


{-| A countdown as `m:ss`, or `h:mm:ss` from an hour up; partial seconds
round up so the display reaches `0:00` exactly at the deadline.
-}
formatCountdown : Int -> String
formatCountdown millis =
    let
        total =
            (max 0 millis + 999) // 1000

        hours =
            total // 3600

        minutes =
            modBy 3600 total // 60

        seconds =
            modBy 60 total
    in
    if hours > 0 then
        String.fromInt hours ++ ":" ++ pad2 minutes ++ ":" ++ pad2 seconds

    else
        String.fromInt minutes ++ ":" ++ pad2 seconds


pad2 : Int -> String
pad2 n =
    String.padLeft 2 '0' (String.fromInt n)
