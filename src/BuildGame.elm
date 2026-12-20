module BuildGame exposing
    ( Settings, Schedule, Phase(..)
    , defaultSettings, endAt, phaseOf, isBuilding
    , clampMaxParticipants, clampBuildMinutes, maxParticipantsLimit, maxBuildMinutes
    , startAtFromClock, clockText, formatCountdown
    , Route, RouteRole(..), parseRoute
    , Kind(..), Event(..), Welcome, Joined, SeatUpdate, Counts, ErrorInfo, eventDecoder
    , sanitizeName, maxNameLength
    , GridFit, fitGrid
    )

{-| Competition ("Kisa") mode: a timed build-off run by the notes/signaling
`CompetitionRoom` (see `docs/plans/competition-mode.md`). The server holds the
settings, the starting board and kit, every seat and every accepted build; this
module has the pure parts of the client: routes, the schedule and its phases,
the server messages, names, and the spectator grid layout.

@docs Settings, Schedule, Phase
@docs defaultSettings, endAt, phaseOf, isBuilding
@docs clampMaxParticipants, clampBuildMinutes, maxParticipantsLimit, maxBuildMinutes
@docs startAtFromClock, clockText, formatCountdown
@docs Route, RouteRole, parseRoute
@docs Kind, Event, Welcome, Joined, SeatUpdate, Counts, ErrorInfo, eventDecoder
@docs sanitizeName, maxNameLength
@docs GridFit, fitGrid

-}

import CompetitionStage exposing (Stage)
import Json.Decode as Decode exposing (Decoder)
import Time


{-| What the share dialog sends when it creates a competition: seat limit,
start time (epoch milliseconds) and building time in minutes.
-}
type alias Settings =
    { maxParticipants : Int
    , startAt : Int
    , buildMinutes : Int
    }


{-| The server's settings for a competition (`settings` in `welcome`,
`joined` and `settings` messages).
-}
type alias Schedule =
    { maxParticipants : Int
    , startAt : Int
    , endAt : Int
    , buildMinutes : Int
    }


{-| Where a competition is at a given moment: waiting with the milliseconds
until start, building with the milliseconds left, or finished.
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


{-| The most participants a competition can have.
-}
maxParticipantsLimit : Int
maxParticipantsLimit =
    50


{-| Keep the seat limit within 1–50.
-}
clampMaxParticipants : Int -> Int
clampMaxParticipants =
    clamp 1 maxParticipantsLimit


{-| The longest building time, in minutes.
-}
maxBuildMinutes : Int
maxBuildMinutes =
    120


{-| Keep the building time within 1–120 minutes.
-}
clampBuildMinutes : Int -> Int
clampBuildMinutes =
    clamp 1 maxBuildMinutes


{-| When building time of dialog settings runs out (epoch milliseconds).
-}
endAt : Settings -> Int
endAt settings =
    settings.startAt + settings.buildMinutes * 60000


{-| The phase at `now` (server time, epoch milliseconds).
-}
phaseOf : Int -> Schedule -> Phase
phaseOf now schedule =
    if now < schedule.startAt then
        Waiting (schedule.startAt - now)

    else if now < schedule.endAt then
        Building (schedule.endAt - now)

    else
        Finished


{-| True while participants may build.
-}
isBuilding : Int -> Schedule -> Bool
isBuilding now schedule =
    case phaseOf now schedule of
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



-- ── Routes ────────────────────────────────────────────────────────────────────


{-| A competition hash route: the room (upper case) and who opens it.
-}
type alias Route =
    { room : String
    , role : RouteRole
    }


{-| `#/game/ROOM` (participant), `#/game/ROOM/watch` (spectator) or
`#/game/ROOM/host/KEY` (host).
-}
type RouteRole
    = Participant
    | Spectator
    | Host String


{-| Read a competition route from a URL or hash. A participant link ignores
anything after the room (an old `/b/...` payload): the board comes from the
server.
-}
parseRoute : String -> Maybe Route
parseRoute hash =
    let
        fragment =
            case String.split "#" hash of
                _ :: after :: _ ->
                    after

                _ ->
                    hash
    in
    case String.split "/" (String.trim fragment) of
        "" :: "game" :: room :: rest ->
            routeOf room rest

        "game" :: room :: rest ->
            routeOf room rest

        _ ->
            Nothing


routeOf : String -> List String -> Maybe Route
routeOf room rest =
    if validRoom room then
        let
            upper =
                String.toUpper room
        in
        case rest of
            "watch" :: _ ->
                Just { room = upper, role = Spectator }

            "host" :: key :: _ ->
                if validHostKey key then
                    Just { room = upper, role = Host key }

                else
                    Just { room = upper, role = Spectator }

            "host" :: [] ->
                Just { room = upper, role = Spectator }

            _ ->
                Just { room = upper, role = Participant }

    else
        Nothing


validRoom : String -> Bool
validRoom room =
    String.length room >= 4 && String.length room <= 16 && String.all Char.isAlphaNum room && String.all isAscii room


validHostKey : String -> Bool
validHostKey key =
    String.length key >= 22 && String.length key <= 64 && String.all (\c -> isAscii c && (Char.isAlphaNum c || c == '-' || c == '_')) key


isAscii : Char -> Bool
isAscii c =
    Char.toCode c < 128



-- ── Server messages ───────────────────────────────────────────────────────────


{-| A free competition accepts any build; a set competition keeps everyone to
the starter's kit and glued base.
-}
type Kind
    = Free
    | Set


{-| The first message on every socket.
-}
type alias Welcome =
    { roomId : String
    , now : Int
    , kind : Kind
    , schedule : Schedule
    , seatsTaken : Int
    , starterBytes : List Int
    , stage : Maybe Stage
    , namesShown : Maybe Bool
    }


{-| A participant's seat: `bytes` is the last accepted build (absent → the starter).
-}
type alias Joined =
    { seat : Int
    , name : String
    , resumed : Bool
    , now : Int
    , schedule : Schedule
    , bytes : Maybe (List Int)
    , bricks : Int
    , modelAt : Maybe Int
    }


{-| A seat as spectators see it. The first one is full; later ones are partial:
the build and the thumbnail come only when they changed. `name` is absent while
the host hides names (phase 2 F2); `anon` is the seat's display number.
-}
type alias SeatUpdate =
    { seat : Int
    , name : Maybe String
    , anon : Maybe Int
    , online : Bool
    , bricks : Int
    , modelAt : Maybe Int
    , bytes : Maybe (List Int)
    , thumbAt : Maybe Int
    , thumb : Maybe String
    }


{-| Room counters for spectators.
-}
type alias Counts =
    { seatsTaken : Int
    , maxParticipants : Int
    , online : Int
    , spectators : Int
    }


{-| A server error (`code`), with the build rejection reason or the throttle wait.
-}
type alias ErrorInfo =
    { code : String
    , reason : Maybe String
    , retryInMs : Maybe Int
    }


{-| Everything `competition.js` passes to Elm.
-}
type Event
    = WelcomeEvent Welcome
    | JoinedEvent Joined
    | Resync { bytes : List Int, modelAt : Maybe Int }
    | SettingsChanged { now : Int, schedule : Schedule, namesShown : Maybe Bool }
    | StageEvent { stage : Stage, namesShown : Maybe Bool }
    | NamesEvent { shown : Maybe Bool, names : List { seat : Int, name : String } }
    | Seat SeatUpdate
    | SeatRemoved Int
    | CountsEvent Counts
    | HostOk
    | Accepted { modelAt : Maybe Int, bricks : Int, saved : Bool }
    | SaveState Bool
    | NamePrompt String
    | ErrorEvent ErrorInfo
    | Status String
    | Created { roomId : String, hostKey : String }
    | CreateFailed String
    | Unknown String


{-| Decode a competition event; unknown types decode to `Unknown`.
-}
eventDecoder : Decoder Event
eventDecoder =
    Decode.field "type" Decode.string
        |> Decode.andThen eventOfType


eventOfType : String -> Decoder Event
eventOfType kind =
    case kind of
        "welcome" ->
            Decode.succeed Welcome
                |> andMap (Decode.field "roomId" Decode.string)
                |> andMap (Decode.field "now" Decode.int)
                |> andMap (Decode.field "kind" kindDecoder)
                |> andMap (Decode.field "settings" scheduleDecoder)
                |> andMap (optional "seatsTaken" Decode.int |> Decode.map (Maybe.withDefault 0))
                |> andMap (optional "starterBytes" bytesDecoder |> Decode.map (Maybe.withDefault []))
                |> andMap (optional "stage" CompetitionStage.decoder)
                |> andMap namesShownAnywhere
                |> Decode.map WelcomeEvent

        "joined" ->
            Decode.map8 Joined
                (Decode.field "seat" Decode.int)
                (Decode.field "name" Decode.string)
                (optional "resumed" Decode.bool |> Decode.map (Maybe.withDefault False))
                (Decode.field "now" Decode.int)
                (Decode.field "settings" scheduleDecoder)
                (optional "bytes" bytesDecoder)
                (optional "bricks" Decode.int |> Decode.map (Maybe.withDefault 0))
                (optional "modelAt" Decode.int)
                |> Decode.map JoinedEvent

        "resync" ->
            Decode.map2 (\bytes modelAt -> Resync { bytes = bytes, modelAt = modelAt })
                (Decode.field "bytes" bytesDecoder)
                (optional "modelAt" Decode.int)

        "settings" ->
            Decode.map3 (\now schedule shown -> SettingsChanged { now = now, schedule = schedule, namesShown = shown })
                (Decode.field "now" Decode.int)
                (Decode.field "settings" scheduleDecoder)
                namesShownAnywhere

        "stage" ->
            Decode.map2 (\stage shown -> StageEvent { stage = stage, namesShown = shown })
                (Decode.oneOf [ Decode.field "stage" CompetitionStage.decoder, CompetitionStage.decoder ])
                namesShownAnywhere

        "names" ->
            Decode.map2 (\shown names -> NamesEvent { shown = shown, names = names })
                (Decode.oneOf
                    [ Decode.field "shown" Decode.bool |> Decode.map Just
                    , CompetitionStage.namesShownDecoder
                    ]
                )
                (optional "names"
                    (Decode.list
                        (Decode.map2 (\seat name -> { seat = seat, name = name })
                            (Decode.field "seat" Decode.int)
                            (Decode.field "name" Decode.string)
                        )
                    )
                    |> Decode.map (Maybe.withDefault [])
                )

        "seat" ->
            Decode.succeed SeatUpdate
                |> andMap (Decode.field "seat" Decode.int)
                |> andMap (optional "name" Decode.string)
                |> andMap (optional "anon" Decode.int)
                |> andMap (optional "online" Decode.bool |> Decode.map (Maybe.withDefault False))
                |> andMap (optional "bricks" Decode.int |> Decode.map (Maybe.withDefault 0))
                |> andMap (optional "modelAt" Decode.int)
                |> andMap (optional "bytes" bytesDecoder)
                |> andMap (optional "thumbAt" Decode.int)
                |> andMap (optional "thumb" Decode.string)
                |> Decode.map Seat

        "seat_removed" ->
            Decode.map SeatRemoved (Decode.field "seat" Decode.int)

        "counts" ->
            Decode.map4 Counts
                (Decode.field "seatsTaken" Decode.int)
                (Decode.field "maxParticipants" Decode.int)
                (Decode.field "online" Decode.int)
                (Decode.field "spectators" Decode.int)
                |> Decode.map CountsEvent

        "host_ok" ->
            Decode.succeed HostOk

        "accepted" ->
            Decode.map3 (\modelAt bricks saved -> Accepted { modelAt = modelAt, bricks = bricks, saved = saved })
                (optional "modelAt" Decode.int)
                (optional "bricks" Decode.int |> Decode.map (Maybe.withDefault 0))
                (optional "saved" Decode.bool |> Decode.map (Maybe.withDefault True))

        "saveState" ->
            Decode.map SaveState (Decode.field "saved" Decode.bool)

        "namePrompt" ->
            Decode.map NamePrompt (optional "name" Decode.string |> Decode.map (Maybe.withDefault ""))

        "error" ->
            Decode.map3 ErrorInfo
                (Decode.field "code" Decode.string)
                (optional "reason" Decode.string)
                (optional "retryInMs" Decode.int)
                |> Decode.map ErrorEvent

        "status" ->
            Decode.map Status (Decode.field "state" Decode.string)

        "created" ->
            Decode.map2 (\roomId hostKey -> Created { roomId = roomId, hostKey = hostKey })
                (Decode.field "roomId" Decode.string)
                (Decode.field "hostKey" Decode.string)

        "createFailed" ->
            Decode.map CreateFailed (optional "error" Decode.string |> Decode.map (Maybe.withDefault "network"))

        other ->
            Decode.succeed (Unknown other)


andMap : Decoder a -> Decoder (a -> b) -> Decoder b
andMap =
    Decode.map2 (|>)


{-| The names toggle, wherever the server put it: at the top of the message,
in its `settings` or in its `stage`.
-}
namesShownAnywhere : Decoder (Maybe Bool)
namesShownAnywhere =
    Decode.map3
        (\top settings stage ->
            case top of
                Just _ ->
                    top

                Nothing ->
                    case settings of
                        Just _ ->
                            settings

                        Nothing ->
                            stage
        )
        CompetitionStage.namesShownDecoder
        (optional "settings" CompetitionStage.namesShownDecoder |> Decode.map (Maybe.andThen identity))
        (optional "stage" CompetitionStage.namesShownDecoder |> Decode.map (Maybe.andThen identity))


optional : String -> Decoder a -> Decoder (Maybe a)
optional name decoder =
    Decode.maybe (Decode.field name (Decode.nullable decoder))
        |> Decode.map (Maybe.andThen identity)


bytesDecoder : Decoder (List Int)
bytesDecoder =
    Decode.list Decode.int


kindDecoder : Decoder Kind
kindDecoder =
    Decode.string
        |> Decode.map
            (\k ->
                if k == "set" then
                    Set

                else
                    Free
            )


scheduleDecoder : Decoder Schedule
scheduleDecoder =
    Decode.map4 Schedule
        (Decode.field "maxParticipants" Decode.int)
        (Decode.field "startAt" Decode.int)
        (Decode.field "endAt" Decode.int)
        (Decode.field "buildMinutes" Decode.int)



-- ── Names ─────────────────────────────────────────────────────────────────────


{-| The longest participant name, in UTF-16 code units.
-}
maxNameLength : Int
maxNameLength =
    24


{-| A participant name: control characters dropped, whitespace trimmed, at most
24 UTF-16 code units (never splitting a character). `Nothing` when empty.
-}
sanitizeName : String -> Maybe String
sanitizeName raw =
    let
        cleaned =
            raw
                |> String.filter (\c -> not (isControl c))
                |> String.trim

        units c =
            if Char.toCode c > 0xFFFF then
                2

            else
                1

        ( kept, _ ) =
            String.foldl
                (\c ( acc, used ) ->
                    if used + units c <= maxNameLength then
                        ( c :: acc, used + units c )

                    else
                        ( acc, maxNameLength + 1 )
                )
                ( [], 0 )
                cleaned

        name =
            String.trim (String.fromList (List.reverse kept))
    in
    if String.isEmpty name then
        Nothing

    else
        Just name


isControl : Char -> Bool
isControl c =
    let
        code =
            Char.toCode c
    in
    code < 0x20 || (code >= 0x7F && code < 0xA0) || code == 0x2028 || code == 0x2029



-- ── Presentation grid ─────────────────────────────────────────────────────────


{-| The grid layout that fits every card: columns and card width in pixels.
-}
type alias GridFit =
    { cols : Int
    , cardWidth : Int
    }


{-| The largest cards that fit `count` cards in `width` × `height` without
scrolling: each card is `cardWidth` wide, `cardWidth / aspect` tall plus a
`labelPx` caption, with `gap` between cards. Ties keep fewer columns, and the column count never goes
down as cards are added.
-}
fitGrid : { count : Int, width : Int, height : Int, aspect : Float, labelPx : Int, gap : Int } -> GridFit
fitGrid { count, width, height, aspect, labelPx, gap } =
    let
        n =
            max 1 count

        widthForCount k cols =
            let
                rows =
                    (k + cols - 1) // cols

                byWidth =
                    toFloat (width - (cols - 1) * gap) / toFloat cols

                byHeight =
                    (toFloat (height - (rows - 1) * gap) / toFloat rows - toFloat labelPx) * aspect
            in
            max 0 (floor (min byWidth byHeight))

        bestFor k =
            List.range 1 k
                |> List.foldl
                    (\c acc ->
                        let
                            w =
                                widthForCount k c
                        in
                        if w > Tuple.second acc then
                            ( c, w )

                        else
                            acc
                    )
                    ( 1, widthForCount k 1 )
                |> Tuple.first

        -- Never fewer columns than a smaller grid used: adding a card must not
        -- reshuffle the whole wall. More columns than the optimum still fit
        -- (fewer rows), with slightly narrower cards.
        columns =
            List.range 1 n
                |> List.map bestFor
                |> List.maximum
                |> Maybe.withDefault 1
    in
    { cols = columns, cardWidth = widthForCount n columns }
