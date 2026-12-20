module ShareModal exposing
    ( Build
    , Clock
    , Config
    , Created
    , Model
    , Msg(..)
    , ShareKind(..)
    , availableKinds
    , canGenerateQr
    , computeBase64
    , computeHash
    , computeReverseHostUrl
    , computeReverseParticipantUrl
    , computeUrl
    , computeUrlWithLive
    , createCommand
    , defaultKind
    , defaultReverseRoomId
    , gameBaseKinds
    , gameErrorText
    , gameHostUrl
    , gameHostViewUrl
    , gameParticipantUrl
    , gameSettings
    , gameSpectatorUrl
    , gameStarterDocument
    , gameStarterPayload
    , gameStarterProblem
    , generateRoomId
    , hasPlacedUnglued
    , init
    , initWithRoomId
    , isReverseSharingApplicable
    , kindToTestId
    , payloadFor
    , shareHideQr
    , shareShowQr
    , update
    , view
    , viewWithLanguage
    )

{-| Responsive Share Dialog Modal for Brick Play.

Provides a pure Elm QR code and link generator for builds, supporting:

  - Free building mode
  - Parts set mode (resetting loose parts to dock)
  - Partially built set (puzzle preserving board progress)
  - Fixed model mode (locked viewing without catalog)
  - Live crafting (real-time broadcast)
  - Competition ("Kisa"): a timed build-off created on the signaling server
    with a seat limit, a start time, a building time and a starting point;
    the dialog then shows the participant, spectator and host links (see
    `BuildGame` and `docs/plans/competition-mode.md`)

Optimized for mobile touch targets (>=44px close/actions, >=48px selector cards)
and camera readability with a 16px white quiet zone.

-}

import Array
import Base64
import BuildGame
import Flate
import Html exposing (Html, button, div, h2, text)
import Html.Attributes as Attr
import Html.Events
import I18n exposing (Language(..))
import Json.Encode as Encode
import LDraw.Document as Document exposing (Document)
import Link
import QRCode
import Studio.HashPayload as HashPayload exposing (KitItem)
import Svg.Attributes
import Time
import UI.Icon as Icon
import UI.Theme as Theme


{-| The share modes supported across Brick Play.
-}
type ShareKind
    = FreeBuilding
    | PartsSet
    | PartialSet
    | FixedModel
    | LivePreview
    | Game


{-| State of the share modal.
-}
type alias Model =
    { selected : ShareKind
    , copied : Bool
    , reverseSharing : Bool
    , reverseRoomId : String
    , copiedParticipant : Bool
    , copiedHost : Bool
    , showQr : Bool
    , gameMaxParticipants : Int
    , gameStartTime : String
    , gameBuildMinutes : Int
    , gameBase : ShareKind
    , clock : Maybe Clock
    , gameCreated : Maybe Created
    , gameCreating : Bool
    , gameError : Maybe String
    , gameNeedsTotp : Bool
    , gameTotp : String
    , showHostLink : Bool
    }


{-| A competition the server created: its room and the host key.
-}
type alias Created =
    { roomId : String
    , hostKey : String
    }


{-| The time and zone when the dialog opened: game start times are local
clock times turned into epoch milliseconds against it.
-}
type alias Clock =
    { now : Int
    , zone : Time.Zone
    }


{-| Messages handled by ShareModal.
-}
type Msg
    = ToggleReverseSharing
    | SetReverseSharing Bool
    | SetReverseRoomId String
    | ToggleQr
    | SetShowQr Bool
    | SetClock Time.Zone Time.Posix
    | SetGameMaxParticipants String
    | SetGameStartTime String
    | SetGameBuildMinutes String
    | SetGameBase ShareKind
    | SetGameTotp String
    | GameCreating
    | GameCreated Created
    | GameCreateFailed String
    | ResetGame
    | ToggleHostLink


{-| Update ShareModal model state.
-}
update : Msg -> Model -> Model
update msg model =
    case msg of
        ToggleReverseSharing ->
            if isReverseSharingApplicable model.selected then
                { model | reverseSharing = not model.reverseSharing }

            else
                model

        SetReverseSharing val ->
            { model | reverseSharing = val }

        SetReverseRoomId roomId ->
            { model | reverseRoomId = roomId }

        ToggleQr ->
            { model | showQr = not model.showQr }

        SetShowQr val ->
            { model | showQr = val }

        SetClock zone posix ->
            let
                now =
                    Time.posixToMillis posix

                -- Five minutes from now, rounded up to the next five minutes.
                defaultStart =
                    BuildGame.clockText zone (((now + 5 * 60000) // 300000 + 1) * 300000)
            in
            { model
                | clock = Just { now = now, zone = zone }
                , gameStartTime =
                    if String.isEmpty model.gameStartTime then
                        defaultStart

                    else
                        model.gameStartTime
                , reverseRoomId =
                    if model.reverseRoomId == defaultReverseRoomId then
                        generateRoomId now

                    else
                        model.reverseRoomId
            }

        SetGameMaxParticipants raw ->
            case String.toInt (String.trim raw) of
                Just n ->
                    { model | gameMaxParticipants = BuildGame.clampMaxParticipants n }

                Nothing ->
                    model

        SetGameStartTime raw ->
            { model | gameStartTime = raw }

        SetGameBuildMinutes raw ->
            case String.toInt (String.trim raw) of
                Just n ->
                    { model | gameBuildMinutes = BuildGame.clampBuildMinutes n }

                Nothing ->
                    model

        SetGameBase kind ->
            { model | gameBase = kind }

        SetGameTotp raw ->
            { model | gameTotp = String.filter Char.isDigit raw |> String.left 6 }

        GameCreating ->
            { model | gameCreating = True, gameError = Nothing }

        GameCreated created ->
            { model
                | gameCreated = Just created
                , gameCreating = False
                , gameError = Nothing
                , gameNeedsTotp = False
                , gameTotp = ""
                , showQr = True
            }

        GameCreateFailed code ->
            { model
                | gameCreating = False
                , gameError = Just code
                , gameNeedsTotp = model.gameNeedsTotp || code == "totp_required" || code == "totp_invalid"
                , gameTotp =
                    if code == "totp_invalid" then
                        ""

                    else
                        model.gameTotp
            }

        ToggleHostLink ->
            { model | showHostLink = not model.showHostLink }

        ResetGame ->
            { model
                | showHostLink = False
                , gameCreated = Nothing
                , gameCreating = False
                , gameError = Nothing
                , gameTotp = ""
            }


{-| Configuration and callbacks needed to render the modal.
-}
type alias Config msg =
    { language : Language
    , baseUrl : String
    , free : Bool
    , document : Document
    , inventory : List KitItem
    , liveBroadcasting : Bool
    , liveWatchUrl : Maybe String
    , liveViewerCount : Int
    , onToggleBroadcast : msg
    , onClose : msg
    , onSelectKind : ShareKind -> msg
    , onCopyUrl : msg
    , onToggleReverseSharing : msg
    , onCopyParticipantUrl : msg
    , onCopyHostUrl : msg
    , onToggleQr : msg
    , toMsg : Msg -> msg
    , onCreateCompetition : msg
    , onCopyText : String -> msg
    }


{-| The build being shared, as the URL builders need it.
-}
type alias Build =
    { baseUrl : String
    , free : Bool
    , document : Document
    , inventory : List KitItem
    }


{-| Default room alphabet matching WebRTC signaling (excludes 0, 1, O, I).
-}
roomAlphabet : String
roomAlphabet =
    "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"


{-| Deterministic fallback room ID.
-}
defaultReverseRoomId : String
defaultReverseRoomId =
    "7K9P2X4"


{-| Deterministically generate a 7-character room ID from an integer seed.
-}
generateRoomId : Int -> String
generateRoomId seed =
    let
        charsArray =
            Array.fromList (String.toList roomAlphabet)

        step ( currentSeed, acc ) =
            let
                nextSeed =
                    modBy 2147483647 (abs (currentSeed * 1664525 + 1013904223))

                idx =
                    modBy (Array.length charsArray) nextSeed

                char =
                    Array.get idx charsArray |> Maybe.withDefault 'A'
            in
            ( nextSeed, char :: acc )

        ( _, resultChars ) =
            List.foldl (\_ state -> step state) ( abs seed + 1, [] ) (List.range 1 7)
    in
    String.fromList (List.reverse resultChars)


{-| Check whether reverse sharing can be toggled for the kind.
-}
isReverseSharingApplicable : ShareKind -> Bool
isReverseSharingApplicable kind =
    kind /= LivePreview && kind /= Game


{-| Initialize the share modal with a selected kind.
-}
init : ShareKind -> Model
init kind =
    { selected = kind
    , copied = False
    , reverseSharing = False
    , reverseRoomId = defaultReverseRoomId
    , copiedParticipant = False
    , copiedHost = False
    , showQr = False
    , gameMaxParticipants = BuildGame.defaultSettings.maxParticipants
    , gameStartTime = ""
    , gameBuildMinutes = BuildGame.defaultSettings.buildMinutes
    , gameBase = FreeBuilding
    , clock = Nothing
    , gameCreated = Nothing
    , gameCreating = False
    , gameError = Nothing
    , gameNeedsTotp = False
    , gameTotp = ""
    , showHostLink = False
    }


{-| Initialize the share modal with a specific room ID.
-}
initWithRoomId : String -> ShareKind -> Model
initWithRoomId roomId kind =
    { selected = kind
    , copied = False
    , reverseSharing = False
    , reverseRoomId =
        if String.isEmpty roomId then
            defaultReverseRoomId

        else
            roomId
    , copiedParticipant = False
    , copiedHost = False
    , showQr = False
    , gameMaxParticipants = BuildGame.defaultSettings.maxParticipants
    , gameStartTime = ""
    , gameBuildMinutes = BuildGame.defaultSettings.buildMinutes
    , gameBase = FreeBuilding
    , clock = Nothing
    , gameCreated = Nothing
    , gameCreating = False
    , gameError = Nothing
    , gameNeedsTotp = False
    , gameTotp = ""
    , showHostLink = False
    }


{-| Determine the default share kind for a given model state.
-}
defaultKind : { free : Bool, hasInventory : Bool } -> ShareKind
defaultKind config =
    if config.free then
        FreeBuilding

    else if config.hasInventory then
        PartsSet

    else
        FixedModel


{-| Check whether the document contains any unglued placements on the board.
-}
hasPlacedUnglued : Document -> Bool
hasPlacedUnglued doc =
    Document.placements doc
        |> List.any (\p -> not (Document.isPlacementGlued p.id doc))


{-| Calculate the list of share kinds applicable to the current build.
-}
availableKinds : { free : Bool, hasInventory : Bool, hasPlacedUnglued : Bool } -> List ShareKind
availableKinds config =
    let
        baseKinds =
            if config.free then
                [ FreeBuilding, PartsSet, FixedModel ]

            else if config.hasInventory then
                if config.hasPlacedUnglued then
                    [ PartsSet, PartialSet, FixedModel ]

                else
                    [ PartsSet, FixedModel ]

            else
                [ FixedModel ]
    in
    baseKinds ++ [ LivePreview, Game ]


{-| The starting points a game can hand out: the build kinds that leave
something to build (never a fixed model).
-}
gameBaseKinds : { free : Bool, hasInventory : Bool, hasPlacedUnglued : Bool } -> List ShareKind
gameBaseKinds config =
    case List.filter (\k -> k == FreeBuilding || k == PartsSet || k == PartialSet) (availableKinds config) of
        [] ->
            [ FreeBuilding ]

        kinds ->
            kinds


{-| The game's starting point, falling back to the first one available.
-}
effectiveGameBase : Build -> Model -> ShareKind
effectiveGameBase build model =
    let
        kinds =
            gameBaseKinds (buildFlags build)
    in
    if List.member model.gameBase kinds then
        model.gameBase

    else
        List.head kinds |> Maybe.withDefault FreeBuilding


buildFlags : Build -> { free : Bool, hasInventory : Bool, hasPlacedUnglued : Bool }
buildFlags build =
    { free = build.free
    , hasInventory = not (List.isEmpty build.inventory)
    , hasPlacedUnglued = hasPlacedUnglued build.document
    }


{-| The game settings in the dialog, once the clock is known.
-}
gameSettings : Model -> Maybe BuildGame.Settings
gameSettings model =
    Maybe.map
        (\clock ->
            { maxParticipants = model.gameMaxParticipants
            , startAt = BuildGame.startAtFromClock clock.zone clock.now model.gameStartTime // 1000 * 1000
            , buildMinutes = model.gameBuildMinutes
            }
        )
        model.clock


{-| A competition's participant link: `${baseUrl}#/game/${roomId}`.
-}
gameParticipantUrl : String -> String -> String
gameParticipantUrl baseUrl roomId =
    cleanBaseUrl baseUrl ++ "#/game/" ++ roomId


{-| A competition's spectator link (safe to project): `${baseUrl}#/game/${roomId}/watch`.
-}
gameSpectatorUrl : String -> String -> String
gameSpectatorUrl baseUrl roomId =
    gameParticipantUrl baseUrl roomId ++ "/watch"


{-| A competition's host link (keep it secret): `${baseUrl}#/game/${roomId}/host/${hostKey}`.
-}
gameHostUrl : String -> Created -> String
gameHostUrl baseUrl created =
    gameHostViewUrl baseUrl created.roomId ++ "/" ++ created.hostKey


{-| A competition's host view without the key: `${baseUrl}#/game/${roomId}/host`.
It is the host only on a device that stored the key (the creating browser, or
one that opened the host link); elsewhere it says the key is missing. The share
dialog's "Open host view" button uses it, so the key stays out of the address
bar and the browser history of the creating browser.
-}
gameHostViewUrl : String -> String -> String
gameHostViewUrl baseUrl roomId =
    gameParticipantUrl baseUrl roomId ++ "/host"


{-| The starting payload a competition is created with: the chosen starting
point's payload, made from `gameStarterDocument`.
-}
gameStarterPayload : Build -> Model -> List Int
gameStarterPayload build model =
    let
        base =
            effectiveGameBase build model
    in
    payloadFor base build.free (gameStarterDocument (base /= FreeBuilding) build.document) build.inventory


{-| The board a competition starts from, prepared for the server's rules (plan
§4.2, §6.3):

  - every placement glued through a glued submodel reference is glued directly
    (`Document.isPlacementGlued` is transitive, the wire format is not);
  - for a parts set (`set` is True), every loose group (an unglued submodel
    reference) is taken apart into its loose parts, because a set build may not
    hold a loose submodel reference.

-}
gameStarterDocument : Bool -> Document -> Document
gameStarterDocument set doc =
    let
        transitivelyGlued =
            Document.placements doc
                |> List.filter (\p -> Document.isPlacementGlued p.id doc && not (Document.isGlued p.id doc))

        glued =
            List.foldl (\p acc -> Document.setGlued True p.id acc) doc transitivelyGlued
    in
    if set then
        explodeLooseGroups 16 glued

    else
        glued


explodeLooseGroups : Int -> Document -> Document
explodeLooseGroups budget doc =
    case
        Document.placements doc
            |> List.filter (\p -> Document.isSubmodelReference p doc && not (Document.isPlacementGlued p.id doc))
    of
        [] ->
            doc

        first :: _ ->
            if budget <= 0 then
                doc

            else
                explodeLooseGroups (budget - 1) (Document.explodeSubmodel first.id doc |> Document.pruneUnreferencedSubmodels)


{-| Why the competition cannot be created from this starting point, if it
cannot: a parts set whose kit would be empty has nothing to build with.
-}
gameStarterProblem : Language -> Build -> Model -> Maybe String
gameStarterProblem lang build model =
    case HashPayload.decodeBytes (gameStarterPayload build model) of
        Just payload ->
            if payload.mode == HashPayload.Puzzle && List.isEmpty (Maybe.withDefault [] payload.kit) then
                Just
                    (localized lang
                        "Tässä lähtötilanteessa ei ole yhtään irtonaista osaa rakennettavaksi. Valitse vapaa rakentaminen tai jätä osia liimaamatta."
                        "This starting point has no loose parts to build with. Choose free building, or leave some parts unglued."
                    )

            else
                Nothing

        Nothing ->
            Nothing


{-| The `competitionCommand` that creates the competition, once the clock is known.
-}
createCommand : Build -> Model -> Maybe Encode.Value
createCommand build model =
    gameSettings model
        |> Maybe.andThen
            (\settings ->
                if gameStarterProblem En build model == Nothing then
                    Just settings

                else
                    Nothing
            )
        |> Maybe.map
            (\settings ->
                Encode.object
                    ([ ( "cmd", Encode.string "create" )
                     , ( "settings"
                       , Encode.object
                            [ ( "maxParticipants", Encode.int settings.maxParticipants )
                            , ( "startAt", Encode.int settings.startAt )
                            , ( "buildMinutes", Encode.int settings.buildMinutes )

                            -- Names start hidden; the host shows them from the remote.
                            , ( "namesShown", Encode.bool False )
                            ]
                       )
                     , ( "starter", Encode.list Encode.int (gameStarterPayload build model) )
                     ]
                        ++ (if String.length model.gameTotp == 6 then
                                [ ( "totp", Encode.string model.gameTotp ) ]

                            else
                                []
                           )
                    )
            )


{-| A localized message for a `createFailed` error code.
-}
gameErrorText : Language -> String -> String
gameErrorText lang code =
    case ( lang, code ) of
        ( Fi, "rate_limited" ) ->
            "Liian monta kisaa juuri nyt, yritä myöhemmin."

        ( En, "rate_limited" ) ->
            "Too many competitions right now, try again later."

        ( Fi, "quota_exceeded" ) ->
            "Liian monta kisaa juuri nyt, yritä myöhemmin."

        ( En, "quota_exceeded" ) ->
            "Too many competitions right now, try again later."

        ( Fi, "totp_required" ) ->
            "Kisan luominen vaatii järjestäjän varmistuskoodin."

        ( En, "totp_required" ) ->
            "Creating a competition needs an organizer verification code."

        ( Fi, "totp_invalid" ) ->
            "Varmistuskoodi ei kelpaa. Tarkista koodi ja yritä uudelleen."

        ( En, "totp_invalid" ) ->
            "The verification code is not valid. Check it and try again."

        ( Fi, "bad_starter" ) ->
            "Lähtötilannetta ei voi käyttää kisassa: osien määrät eivät täsmää tai liimatuissa osissa on käännöksiä, joita kisapalvelin ei hyväksy. Kokeile toista lähtötilannetta."

        ( En, "bad_starter" ) ->
            "This starting point cannot be used in a competition: its kit does not add up, or glued parts are turned in a way the competition server does not accept. Try another starting point."

        ( Fi, "server_misconfigured" ) ->
            "Kisapalvelimen asetuksissa on virhe. Kerro siitä ylläpidolle."

        ( En, "server_misconfigured" ) ->
            "The competition server is misconfigured. Please tell the administrators."

        ( Fi, "network" ) ->
            "Kisapalvelimeen ei saatu yhteyttä. Yritä uudelleen."

        ( En, "network" ) ->
            "Could not reach the competition server. Try again."

        ( Fi, _ ) ->
            "Kisan luominen epäonnistui (" ++ code ++ "). Yritä uudelleen."

        ( En, _ ) ->
            "Could not create the competition (" ++ code ++ "). Try again."


{-| Convert a share kind to a string for data-testid attributes.
-}
kindToTestId : ShareKind -> String
kindToTestId kind =
    case kind of
        FreeBuilding ->
            "free"

        PartsSet ->
            "parts"

        PartialSet ->
            "partial"

        FixedModel ->
            "fixed"

        LivePreview ->
            "live"

        Game ->
            "game"


{-| Compute the wire-format byte list for a share kind.
-}
payloadFor : ShareKind -> Bool -> Document -> List KitItem -> List Int
payloadFor kind free doc inventory =
    case kind of
        FreeBuilding ->
            Link.freeHash doc

        PartsSet ->
            if free then
                Link.freeShareHash doc

            else
                Link.setShareHash doc inventory

        PartialSet ->
            Link.partialSetHash doc inventory

        FixedModel ->
            Link.fixedModelHash doc

        LivePreview ->
            Link.freeHash doc

        Game ->
            Link.freeHash doc


{-| Compute base64url compressed payload for a share kind.
-}
computeBase64 : ShareKind -> Bool -> Document -> List KitItem -> String
computeBase64 kind free doc inventory =
    let
        bytesList =
            payloadFor kind free doc inventory

        compressed =
            HashPayload.listToBytes bytesList
                |> Flate.deflate
    in
    Base64.fromBytes compressed
        |> Maybe.withDefault ""
        |> String.replace "+" "-"
        |> String.replace "/" "_"
        |> String.replace "=" ""


{-| Compute the pure high-density hash string (`#b/...`) for a share kind.
Uses raw deflate compression via `Flate.deflate` and base64url encoding.
-}
computeHash : ShareKind -> Bool -> Document -> List KitItem -> String
computeHash kind free doc inventory =
    "#b/" ++ computeBase64 kind free doc inventory


{-| Clean base URL by removing hash fragment.
-}
cleanBaseUrl : String -> String
cleanBaseUrl baseUrl =
    case String.split "#" baseUrl of
        first :: _ ->
            first

        [] ->
            baseUrl


{-| Compute the participant URL for reverse sharing:
`${baseUrl}#/play/${roomId}/b/${base64url}`
-}
computeReverseParticipantUrl : String -> String -> ShareKind -> Bool -> Document -> List KitItem -> String
computeReverseParticipantUrl baseUrl roomId kind free doc inventory =
    let
        clean =
            cleanBaseUrl baseUrl

        b64 =
            computeBase64 kind free doc inventory
    in
    clean ++ "#/play/" ++ roomId ++ "/b/" ++ b64


{-| Compute the host grid URL for reverse sharing:
`${baseUrl}#/grid/${roomId}`
-}
computeReverseHostUrl : String -> String -> String
computeReverseHostUrl baseUrl roomId =
    let
        clean =
            cleanBaseUrl baseUrl
    in
    clean ++ "#/grid/" ++ roomId


{-| Compute the full URL for a share kind, ensuring no double hashes.
-}
computeUrl : String -> ShareKind -> Bool -> Document -> List KitItem -> String
computeUrl baseUrl kind free doc inventory =
    computeUrlWithLive baseUrl kind free doc inventory Nothing


{-| Compute the full URL for a share kind, supporting live broadcast watch URLs.
-}
computeUrlWithLive : String -> ShareKind -> Bool -> Document -> List KitItem -> Maybe String -> String
computeUrlWithLive baseUrl kind free doc inventory liveWatchUrl =
    case kind of
        LivePreview ->
            case liveWatchUrl of
                Just url ->
                    url

                Nothing ->
                    let
                        cleanBase =
                            case String.split "#" baseUrl of
                                first :: _ ->
                                    first

                                [] ->
                                    baseUrl
                    in
                    cleanBase ++ "#/watch/connecting"

        _ ->
            let
                cleanBase =
                    case String.split "#" baseUrl of
                        first :: _ ->
                            first

                        [] ->
                            baseUrl

                hash =
                    computeHash kind free doc inventory
            in
            cleanBase ++ hash


kindLabels : Language -> ShareKind -> ( String, String )
kindLabels lang kind =
    case kind of
        FreeBuilding ->
            ( I18n.shareOptionFreeBuilding lang, I18n.shareOptionFreeBuildingDesc lang )

        PartsSet ->
            ( I18n.shareOptionPartsSet lang, I18n.shareOptionPartsSetDesc lang )

        PartialSet ->
            ( I18n.shareOptionPartialSet lang, I18n.shareOptionPartialSetDesc lang )

        FixedModel ->
            ( I18n.shareOptionFixedModel lang, I18n.shareOptionFixedModelDesc lang )

        LivePreview ->
            ( shareOptionLivePreview lang, shareOptionLivePreviewDesc lang )

        Game ->
            ( shareOptionGame lang, shareOptionGameDesc lang )


shareOptionLivePreview : Language -> String
shareOptionLivePreview lang =
    case lang of
        Fi ->
            "Suora lähetys"

        En ->
            "Live Crafting"


shareOptionLivePreviewDesc : Language -> String
shareOptionLivePreviewDesc lang =
    case lang of
        Fi ->
            "Jaa linkki, josta muut näkevät rakentamisesi reaaliajassa"

        En ->
            "Share a readonly link to let others watch you build in real time"


shareOptionGame : Language -> String
shareOptionGame lang =
    case lang of
        Fi ->
            "Kisa"

        En ->
            "Competition"


shareOptionGameDesc : Language -> String
shareOptionGameDesc lang =
    case lang of
        Fi ->
            "Ajastettu rakennuskisa: osallistujat rakentavat yhtä aikaa, ja näet mallit ruudukossa"

        En ->
            "Timed build-off: participants build at the same time and you watch their builds in a grid"


{-| Render the responsive share modal.
-}
view : Config msg -> Model -> Html msg
view config model =
    viewWithLanguage config.language config model


{-| Render the modal explicitly with a given language.
-}
viewWithLanguage : Language -> Config msg -> Model -> Html msg
viewWithLanguage lang config model =
    let
        hasPlaced =
            hasPlacedUnglued config.document

        kinds =
            availableKinds
                { free = config.free
                , hasInventory = not (List.isEmpty config.inventory)
                , hasPlacedUnglued = hasPlaced
                }

        fullUrl =
            computeUrlWithLive config.baseUrl model.selected config.free config.document config.inventory config.liveWatchUrl
    in
    div
        [ Attr.attribute "role" "dialog"
        , Attr.attribute "aria-modal" "true"
        , Attr.attribute "aria-label" (I18n.shareModalTitle lang)
        , Attr.style "position" "fixed"
        , Attr.style "inset" "0"
        , Attr.style "z-index" "99999"
        , Attr.style "display" "flex"
        , Attr.style "align-items" "center"
        , Attr.style "justify-content" "center"
        , Attr.style "padding" "12px"
        , Attr.style "box-sizing" "border-box"
        ]
        [ -- Clickable backdrop for closing
          div
            [ Attr.attribute "data-testid" "share-modal-backdrop"
            , Attr.style "position" "absolute"
            , Attr.style "inset" "0"
            , Attr.style "background" "color-mix(in srgb, #000 65%, transparent)"
            , Attr.style "backdrop-filter" "blur(8px)"
            , Attr.style "-webkit-backdrop-filter" "blur(8px)"
            , Html.Events.onClick config.onClose
            ]
            []
        , -- Modal Card
          div
            [ Attr.attribute "data-testid" "share-modal"
            , Attr.class "share-modal-card"
            , Attr.style "position" "relative"
            , Attr.style "z-index" "1"
            , Attr.style "max-height" "calc(100vh - 24px)"
            , Attr.style "width" "100%"
            , Attr.style "background" Theme.panelSurface
            , Attr.style "color" Theme.textPrimary
            , Attr.style "border" ("1px solid " ++ Theme.borderDefault)
            , Attr.style "border-radius" "12px"
            , Attr.style "box-shadow" "0 20px 25px -5px rgba(0, 0, 0, 0.4), 0 8px 10px -6px rgba(0, 0, 0, 0.3)"
            , Attr.style "display" "flex"
            , Attr.style "flex-direction" "column"
            , Attr.style "overflow-y" "auto"
            , Attr.style "box-sizing" "border-box"
            ]
            [ -- Modal Header
              div
                [ Attr.style "display" "flex"
                , Attr.style "align-items" "center"
                , Attr.style "justify-content" "space-between"
                , Attr.style "padding" "12px 16px"
                , Attr.style "border-bottom" ("1px solid " ++ Theme.borderDefault)
                ]
                [ h2
                    [ Attr.style "margin" "0"
                    , Attr.style "font-size" "15px"
                    , Attr.style "font-weight" "600"
                    , Attr.style "letter-spacing" "-0.01em"
                    ]
                    [ text (I18n.shareModalTitle lang) ]
                , button
                    [ Attr.type_ "button"
                    , Attr.attribute "aria-label" (I18n.shareClose lang)
                    , Attr.attribute "data-testid" "share-modal-close"
                    , Html.Events.onClick config.onClose
                    , Attr.style "min-width" "44px"
                    , Attr.style "min-height" "44px"
                    , Attr.style "display" "inline-flex"
                    , Attr.style "align-items" "center"
                    , Attr.style "justify-content" "center"
                    , Attr.style "background" "transparent"
                    , Attr.style "border" "none"
                    , Attr.style "border-radius" "6px"
                    , Attr.style "cursor" "pointer"
                    , Attr.style "color" Theme.textMuted
                    , Attr.style "padding" "0"
                    ]
                    [ Icon.feather "x" ]
                ]
            , -- Modal Body
              div
                [ Attr.class "share-modal-body"
                , Attr.style "padding" "16px"
                , Attr.style "box-sizing" "border-box"
                ]
                [ -- Left column: Feature selector cards and mode options
                  div
                    [ Attr.attribute "data-testid" "share-modal-left-column"
                    , Attr.style "display" "flex"
                    , Attr.style "flex-direction" "column"
                    , Attr.style "gap" "12px"
                    ]
                    [ div
                        [ Attr.attribute "role" "radiogroup"
                        , Attr.attribute "aria-label" (I18n.shareModalTitle lang)
                        , Attr.style "display" "flex"
                        , Attr.style "flex-direction" "column"
                        , Attr.style "gap" "8px"
                        ]
                        (List.map (viewRadioCard lang model.selected config.onSelectKind) kinds)
                    , viewReverseToggle lang model.reverseSharing (isReverseSharingApplicable model.selected) config.onToggleReverseSharing
                    ]
                , -- Right column: Link cards, action buttons, QR code, live broadcast controls
                  div
                    [ Attr.attribute "data-testid" "share-modal-right-column"
                    , Attr.style "display" "flex"
                    , Attr.style "flex-direction" "column"
                    , Attr.style "gap" "12px"
                    ]
                    (viewRightColumn lang config model fullUrl)
                ]
            ]
        ]


shareShowQr : Language -> String
shareShowQr lang =
    case lang of
        Fi ->
            "Näytä QR-koodi"

        En ->
            "Show QR code"


shareHideQr : Language -> String
shareHideQr lang =
    case lang of
        Fi ->
            "Piilota QR-koodi"

        En ->
            "Hide QR code"


canGenerateQr : String -> Bool
canGenerateQr url =
    case QRCode.fromString url of
        Ok _ ->
            True

        Err _ ->
            False


viewQrToggleCustom : Language -> Bool -> msg -> String -> Html msg
viewQrToggleCustom lang showQr onToggle testId =
    button
        [ Attr.type_ "button"
        , Attr.attribute "data-testid" testId
        , Attr.attribute "aria-expanded"
            (if showQr then
                "true"

             else
                "false"
            )
        , Html.Events.onClick onToggle
        , Attr.class "qr-toggle-mobile"
        , Attr.style "min-height" "44px"
        , Attr.style "width" "100%"
        , Attr.style "align-items" "center"
        , Attr.style "justify-content" "center"
        , Attr.style "gap" "8px"
        , Attr.style "padding" "8px 14px"
        , Attr.style "border-radius" "8px"
        , Attr.style "font-weight" "600"
        , Attr.style "font-size" "13px"
        , Attr.style "cursor" "pointer"
        , Attr.style "border" ("1px solid " ++ Theme.borderDefault)
        , Attr.style "background" Theme.panelSubtleBackground
        , Attr.style "color" Theme.textPrimary
        , Attr.style "transition" "background-color 0.15s ease, border-color 0.15s ease"
        ]
        [ Icon.feather
            (if showQr then
                "chevron-up"

             else
                "chevron-down"
            )
        , text
            (if showQr then
                shareHideQr lang

             else
                shareShowQr lang
            )
        ]


viewQrToggle : Language -> Bool -> msg -> Html msg
viewQrToggle lang showQr onToggle =
    viewQrToggleCustom lang showQr onToggle "share-qr-toggle"


viewRightColumn : Language -> Config msg -> Model -> String -> List (Html msg)
viewRightColumn lang config model fullUrl =
    if model.selected == Game then
        viewGameColumn lang config model

    else if model.reverseSharing then
        [ viewParticipantCard lang
            config
            model
            (computeReverseParticipantUrl config.baseUrl model.reverseRoomId model.selected config.free config.document config.inventory)
        , viewHostCard lang config model (computeReverseHostUrl config.baseUrl model.reverseRoomId)
        ]

    else if model.selected == LivePreview then
        if config.liveBroadcasting then
            let
                hasQr =
                    canGenerateQr fullUrl
            in
            [ viewLiveBadge lang config.liveViewerCount ]
                ++ (if hasQr then
                        [ viewQrToggle lang model.showQr config.onToggleQr
                        , viewQrCode lang fullUrl model.showQr
                        ]

                    else
                        []
                   )
                ++ [ viewCopyButton lang model.copied config.onCopyUrl fullUrl
                   , viewBroadcastButton lang True config.onToggleBroadcast
                   ]

        else
            [ div
                [ Attr.style "display" "flex"
                , Attr.style "flex-direction" "column"
                , Attr.style "gap" "12px"
                , Attr.style "padding" "6px 0"
                ]
                [ viewBroadcastButton lang False config.onToggleBroadcast ]
            ]

    else
        let
            hasQr =
                canGenerateQr fullUrl
        in
        [ div
            [ Attr.attribute "data-testid" "share-default-card"
            , Attr.style "display" "flex"
            , Attr.style "flex-direction" "column"
            , Attr.style "gap" "8px"
            , Attr.style "padding" "12px"
            , Attr.style "border-radius" "8px"
            , Attr.style "border" ("1px solid " ++ Theme.borderDefault)
            , Attr.style "background" Theme.panelSubtleBackground
            ]
            ((if hasQr then
                [ viewQrToggle lang model.showQr config.onToggleQr
                , viewQrCode lang fullUrl model.showQr
                ]

              else
                []
             )
                ++ [ viewCopyButton lang model.copied config.onCopyUrl fullUrl ]
            )
        ]


viewLiveBadge : Language -> Int -> Html msg
viewLiveBadge lang count =
    div
        [ Attr.attribute "data-testid" "live-broadcast-badge"
        , Attr.style "display" "flex"
        , Attr.style "align-items" "center"
        , Attr.style "justify-content" "center"
        , Attr.style "gap" "6px"
        , Attr.style "padding" "6px 12px"
        , Attr.style "border-radius" "6px"
        , Attr.style "background" "rgba(239, 68, 68, 0.15)"
        , Attr.style "border" "1px solid rgba(239, 68, 68, 0.3)"
        , Attr.style "color" "#ef4444"
        , Attr.style "font-size" "12px"
        , Attr.style "font-weight" "600"
        ]
        [ div
            [ Attr.style "width" "6px"
            , Attr.style "height" "6px"
            , Attr.style "border-radius" "50%"
            , Attr.style "background" "#ef4444"
            ]
            []
        , text
            (case lang of
                Fi ->
                    "LIVE · "
                        ++ String.fromInt count
                        ++ (if count == 1 then
                                " katsoja"

                            else
                                " katsojaa"
                           )

                En ->
                    "LIVE · "
                        ++ String.fromInt count
                        ++ (if count == 1 then
                                " viewer"

                            else
                                " viewers"
                           )
            )
        ]


viewBroadcastButton : Language -> Bool -> msg -> Html msg
viewBroadcastButton lang isBroadcasting onToggle =
    button
        [ Attr.type_ "button"
        , Attr.attribute "data-testid"
            (if isBroadcasting then
                "stop-broadcast-button"

             else
                "start-broadcast-button"
            )
        , Html.Events.onClick onToggle
        , Attr.style "min-height" "44px"
        , Attr.style "width" "100%"
        , Attr.style "display" "inline-flex"
        , Attr.style "align-items" "center"
        , Attr.style "justify-content" "center"
        , Attr.style "gap" "8px"
        , Attr.style "padding" "10px 16px"
        , Attr.style "border-radius" "8px"
        , Attr.style "font-weight" "600"
        , Attr.style "font-size" "13px"
        , Attr.style "cursor" "pointer"
        , Attr.style "border"
            (if isBroadcasting then
                "1px solid #dc2626"

             else
                "1px solid " ++ Theme.borderDefault
            )
        , Attr.style "background"
            (if isBroadcasting then
                "#dc2626"

             else
                Theme.brandYellow
            )
        , Attr.style "color"
            (if isBroadcasting then
                "#ffffff"

             else
                Theme.brand
            )
        ]
        [ Icon.feather
            (if isBroadcasting then
                "square"

             else
                "radio"
            )
        , text
            (if isBroadcasting then
                case lang of
                    Fi ->
                        "Lopeta suora lähetys"

                    En ->
                        "Stop Live Crafting"

             else
                case lang of
                    Fi ->
                        "Aloita suora lähetys"

                    En ->
                        "Start Live Crafting"
            )
        ]


viewRadioCard : Language -> ShareKind -> (ShareKind -> msg) -> ShareKind -> Html msg
viewRadioCard lang currentSelected onSelect kind =
    let
        isSelected =
            currentSelected == kind

        ( title, desc ) =
            kindLabels lang kind
    in
    div
        [ Attr.attribute "role" "radio"
        , Attr.attribute "aria-checked"
            (if isSelected then
                "true"

             else
                "false"
            )
        , Attr.attribute "tabindex" "0"
        , Attr.attribute "data-testid" ("share-kind-" ++ kindToTestId kind)
        , Html.Events.onClick (onSelect kind)
        , Attr.style "min-height" "48px"
        , Attr.style "display" "flex"
        , Attr.style "align-items" "center"
        , Attr.style "gap" "10px"
        , Attr.style "padding" "8px 12px"
        , Attr.style "border-radius" "8px"
        , Attr.style "border"
            (if isSelected then
                "2px solid " ++ Theme.brandYellow

             else
                "1px solid " ++ Theme.borderDefault
            )
        , Attr.style "background"
            (if isSelected then
                Theme.panelSubtleBackground

             else
                "transparent"
            )
        , Attr.style "cursor" "pointer"
        , Attr.style "box-sizing" "border-box"
        ]
        [ div
            [ Attr.style "width" "18px"
            , Attr.style "height" "18px"
            , Attr.style "border-radius" "50%"
            , Attr.style "border"
                ("2px solid "
                    ++ (if isSelected then
                            Theme.brandYellow

                        else
                            Theme.textMuted
                       )
                )
            , Attr.style "display" "flex"
            , Attr.style "align-items" "center"
            , Attr.style "justify-content" "center"
            , Attr.style "flex-shrink" "0"
            ]
            [ if isSelected then
                div
                    [ Attr.style "width" "10px"
                    , Attr.style "height" "10px"
                    , Attr.style "border-radius" "50%"
                    , Attr.style "background" Theme.brandYellow
                    ]
                    []

              else
                text ""
            ]
        , div
            [ Attr.style "display" "flex"
            , Attr.style "flex-direction" "column"
            , Attr.style "gap" "2px"
            ]
            [ div
                [ Attr.style "font-size" "13px"
                , Attr.style "font-weight" "600"
                , Attr.style "color" Theme.textPrimary
                ]
                [ text title ]
            , div
                [ Attr.style "font-size" "11px"
                , Attr.style "color" Theme.textMuted
                , Attr.style "line-height" "1.3"
                ]
                [ text desc ]
            ]
        ]


viewQrCode : Language -> String -> Bool -> Html msg
viewQrCode lang url showQr =
    case QRCode.fromString url of
        Ok qrCode ->
            div
                [ Attr.attribute "data-testid" "share-qr-container"
                , Attr.class
                    (if showQr then
                        ""

                     else
                        "qr-container-collapsed"
                    )
                , Attr.style "display" "flex"
                , Attr.style "flex-direction" "column"
                , Attr.style "align-items" "center"
                , Attr.style "gap" "8px"
                , Attr.style "margin" "8px 0"
                ]
                [ div
                    [ Attr.attribute "data-testid" "share-qr-code"
                    , Attr.style "background" "#ffffff"
                    , Attr.style "padding" "16px"
                    , Attr.style "border-radius" "8px"
                    , Attr.style "display" "flex"
                    , Attr.style "align-items" "center"
                    , Attr.style "justify-content" "center"
                    , Attr.style "box-shadow" "0 2px 6px rgba(0, 0, 0, 0.15)"
                    , Attr.style "width" "180px"
                    , Attr.style "height" "180px"
                    , Attr.style "box-sizing" "border-box"
                    ]
                    [ QRCode.toSvg
                        [ Svg.Attributes.width "100%"
                        , Svg.Attributes.height "100%"
                        ]
                        qrCode
                    ]
                , div
                    [ Attr.attribute "data-testid" "share-qr-hint"
                    , Attr.style "font-size" "11px"
                    , Attr.style "color" Theme.textMuted
                    , Attr.style "text-align" "center"
                    ]
                    [ text (I18n.shareScanQrHint lang) ]
                ]

        Err _ ->
            text ""


viewSquareCopyButton : Bool -> String -> String -> msg -> String -> Html msg
viewSquareCopyButton copied normalTitle copiedTitle onCopy testId =
    button
        [ Attr.type_ "button"
        , Attr.attribute "data-testid" testId
        , Attr.attribute "aria-label"
            (if copied then
                copiedTitle

             else
                normalTitle
            )
        , Attr.title
            (if copied then
                copiedTitle

             else
                normalTitle
            )
        , Html.Events.onClick onCopy
        , Attr.style "width" "34px"
        , Attr.style "height" "34px"
        , Attr.style "display" "inline-flex"
        , Attr.style "align-items" "center"
        , Attr.style "justify-content" "center"
        , Attr.style "flex-shrink" "0"
        , Attr.style "border-radius" "6px"
        , Attr.style "cursor" "pointer"
        , Attr.style "border"
            (if copied then
                "1px solid #16a34a"

             else
                "1px solid " ++ Theme.brandYellow
            )
        , Attr.style "background"
            (if copied then
                "#16a34a"

             else
                Theme.brandYellow
            )
        , Attr.style "color"
            (if copied then
                Theme.textOnDark

             else
                Theme.brand
            )
        , Attr.style "box-sizing" "border-box"
        ]
        [ if copied then
            Icon.feather "check"

          else
            Icon.feather "copy"
        , Html.span
            [ Attr.class "sr-only" ]
            [ text
                (if copied then
                    copiedTitle

                 else
                    normalTitle
                )
            ]
        ]


viewCopyButton : Language -> Bool -> msg -> String -> Html msg
viewCopyButton lang copied onCopy fullUrl =
    div
        [ Attr.style "display" "flex"
        , Attr.style "gap" "6px"
        , Attr.style "align-items" "center"
        ]
        [ Html.input
            [ Attr.type_ "text"
            , Attr.readonly True
            , Attr.value fullUrl
            , Attr.attribute "data-testid" "share-url-field"
            , Attr.style "flex" "1"
            , Attr.style "min-width" "0"
            , Attr.style "height" "34px"
            , Attr.style "padding" "0 10px"
            , Attr.style "border-radius" "6px"
            , Attr.style "border" ("1px solid " ++ Theme.borderDefault)
            , Attr.style "background" Theme.panelSurface
            , Attr.style "color" Theme.textPrimary
            , Attr.style "font-size" "11px"
            , Attr.style "font-family" "monospace"
            , Attr.style "box-sizing" "border-box"
            ]
            []
        , viewSquareCopyButton
            copied
            (I18n.shareCopyLink lang)
            (I18n.shareCopiedLink lang)
            onCopy
            "share-copy-button"
        ]


viewReverseToggle : Language -> Bool -> Bool -> msg -> Html msg
viewReverseToggle lang isReverse isEnabled onToggle =
    let
        baseAttrs =
            [ Attr.attribute "role" "checkbox"
            , Attr.attribute "aria-checked"
                (if isReverse then
                    "true"

                 else
                    "false"
                )
            , Attr.attribute "data-testid" "reverse-sharing-toggle"
            , Attr.style "min-height" "48px"
            , Attr.style "display" "flex"
            , Attr.style "align-items" "center"
            , Attr.style "gap" "10px"
            , Attr.style "padding" "8px 12px"
            , Attr.style "border-radius" "8px"
            , Attr.style "box-sizing" "border-box"
            ]

        interactiveAttrs =
            if isEnabled then
                [ Attr.attribute "tabindex" "0"
                , Html.Events.onClick onToggle
                , Attr.style "border"
                    (if isReverse then
                        "2px solid " ++ Theme.brandYellow

                     else
                        "1px solid " ++ Theme.borderDefault
                    )
                , Attr.style "background"
                    (if isReverse then
                        Theme.panelSubtleBackground

                     else
                        "transparent"
                    )
                , Attr.style "cursor" "pointer"
                ]

            else
                [ Attr.attribute "aria-disabled" "true"
                , Attr.attribute "tabindex" "-1"
                , Attr.style "border" ("1px solid " ++ Theme.borderDefault)
                , Attr.style "background" "transparent"
                , Attr.style "cursor" "not-allowed"
                , Attr.style "opacity" "0.45"
                ]
    in
    div (baseAttrs ++ interactiveAttrs)
        [ div
            [ Attr.style "width" "18px"
            , Attr.style "height" "18px"
            , Attr.style "border-radius" "4px"
            , Attr.style "border"
                ("2px solid "
                    ++ (if not isEnabled then
                            Theme.textMuted

                        else if isReverse then
                            Theme.brandYellow

                        else
                            Theme.textMuted
                       )
                )
            , Attr.style "display" "flex"
            , Attr.style "align-items" "center"
            , Attr.style "justify-content" "center"
            , Attr.style "flex-shrink" "0"
            , Attr.style "background"
                (if isEnabled && isReverse then
                    Theme.brandYellow

                 else
                    "transparent"
                )
            , Attr.style "color" Theme.brand
            ]
            [ if isEnabled && isReverse then
                Icon.featherSized 12 "check"

              else
                text ""
            ]
        , div
            [ Attr.style "display" "flex"
            , Attr.style "flex-direction" "column"
            , Attr.style "gap" "2px"
            ]
            [ div
                [ Attr.style "font-size" "13px"
                , Attr.style "font-weight" "600"
                , Attr.style "color"
                    (if isEnabled then
                        Theme.textPrimary

                     else
                        Theme.textMuted
                    )
                ]
                [ text
                    (case lang of
                        Fi ->
                            "Rinnakkaisleikki"

                        En ->
                            "Reverse sharing (participant grid)"
                    )
                ]
            , div
                [ Attr.style "font-size" "11px"
                , Attr.style "color" Theme.textMuted
                , Attr.style "line-height" "1.3"
                ]
                [ text
                    (case lang of
                        Fi ->
                            "Kerää osallistujien mallit reaaliaikaiseen ruudukkoon"

                        En ->
                            "Collect participants' builds into a real-time monitoring grid"
                    )
                ]
            ]
        ]


viewParticipantCard : Language -> Config msg -> Model -> String -> Html msg
viewParticipantCard lang config model participantUrl =
    let
        hasQr =
            canGenerateQr participantUrl
    in
    div
        [ Attr.attribute "data-testid" "reverse-participant-card"
        , Attr.style "display" "flex"
        , Attr.style "flex-direction" "column"
        , Attr.style "gap" "8px"
        , Attr.style "padding" "12px"
        , Attr.style "border-radius" "8px"
        , Attr.style "border" ("1px solid " ++ Theme.borderDefault)
        , Attr.style "background" Theme.panelSubtleBackground
        ]
        ((if hasQr then
            [ viewQrToggleCustom lang model.showQr config.onToggleQr "participant-qr-toggle"
            , viewParticipantQrCode lang participantUrl model.showQr
            ]

          else
            []
         )
            ++ [ div
                    [ Attr.style "display" "flex"
                    , Attr.style "flex-direction" "column"
                    , Attr.style "gap" "2px"
                    ]
                    [ div
                        [ Attr.style "font-size" "13px"
                        , Attr.style "font-weight" "600"
                        , Attr.style "color" Theme.textPrimary
                        ]
                        [ text
                            (case lang of
                                Fi ->
                                    "Osallistujan linkki"

                                En ->
                                    "Participant link"
                            )
                        ]
                    , div
                        [ Attr.style "font-size" "11px"
                        , Attr.style "color" Theme.textMuted
                        , Attr.style "line-height" "1.3"
                        ]
                        [ text
                            (case lang of
                                Fi ->
                                    "Jaa tämä linkki rakentajille. Jokainen avaaja näkyy reaaliajassa ruudukossasi."

                                En ->
                                    "Share this link with builders. Each participant will appear in real time on your grid."
                            )
                        ]
                    ]
               ]
            ++ [ div
                    [ Attr.style "display" "flex"
                    , Attr.style "gap" "6px"
                    , Attr.style "align-items" "center"
                    ]
                    [ Html.input
                        [ Attr.type_ "text"
                        , Attr.readonly True
                        , Attr.value participantUrl
                        , Attr.attribute "data-testid" "participant-url-field"
                        , Attr.style "flex" "1"
                        , Attr.style "min-width" "0"
                        , Attr.style "height" "34px"
                        , Attr.style "padding" "0 10px"
                        , Attr.style "border-radius" "6px"
                        , Attr.style "border" ("1px solid " ++ Theme.borderDefault)
                        , Attr.style "background" Theme.panelSurface
                        , Attr.style "color" Theme.textPrimary
                        , Attr.style "font-size" "11px"
                        , Attr.style "font-family" "monospace"
                        , Attr.style "box-sizing" "border-box"
                        ]
                        []
                    , viewSquareCopyButton
                        model.copiedParticipant
                        (case lang of
                            Fi ->
                                "Kopioi linkki"

                            En ->
                                "Copy link"
                        )
                        (case lang of
                            Fi ->
                                "Kopioitu!"

                            En ->
                                "Copied!"
                        )
                        config.onCopyParticipantUrl
                        "copy-participant-url"
                    ]
               ]
        )


viewHostCard : Language -> Config msg -> Model -> String -> Html msg
viewHostCard lang config model hostUrl =
    div
        [ Attr.attribute "data-testid" "reverse-host-card"
        , Attr.style "display" "flex"
        , Attr.style "flex-direction" "column"
        , Attr.style "gap" "8px"
        , Attr.style "padding" "12px"
        , Attr.style "border-radius" "8px"
        , Attr.style "border" ("1px solid " ++ Theme.borderDefault)
        , Attr.style "background" Theme.panelSubtleBackground
        ]
        [ div
            [ Attr.style "display" "flex"
            , Attr.style "flex-direction" "column"
            , Attr.style "gap" "2px"
            ]
            [ div
                [ Attr.style "font-size" "13px"
                , Attr.style "font-weight" "600"
                , Attr.style "color" Theme.textPrimary
                ]
                [ text
                    (case lang of
                        Fi ->
                            "Ohjaajan linkki"

                        En ->
                            "Host grid link"
                    )
                ]
            , div
                [ Attr.style "font-size" "11px"
                , Attr.style "color" Theme.textMuted
                , Attr.style "line-height" "1.3"
                ]
                [ text
                    (case lang of
                        Fi ->
                            "Pidä tämä linkki itselläsi nähdäksesi kaikki osallistujat."

                        En ->
                            "Keep this link to yourself to monitor all participants."
                    )
                ]
            ]
        , div
            [ Attr.style "display" "flex"
            , Attr.style "gap" "6px"
            , Attr.style "align-items" "center"
            ]
            [ Html.input
                [ Attr.type_ "text"
                , Attr.readonly True
                , Attr.value hostUrl
                , Attr.attribute "data-testid" "host-url-field"
                , Attr.style "flex" "1"
                , Attr.style "min-width" "0"
                , Attr.style "height" "34px"
                , Attr.style "padding" "0 10px"
                , Attr.style "border-radius" "6px"
                , Attr.style "border" ("1px solid " ++ Theme.borderDefault)
                , Attr.style "background" Theme.panelSurface
                , Attr.style "color" Theme.textPrimary
                , Attr.style "font-size" "11px"
                , Attr.style "font-family" "monospace"
                , Attr.style "box-sizing" "border-box"
                ]
                []
            , viewSquareCopyButton
                model.copiedHost
                (case lang of
                    Fi ->
                        "Kopioi ruudukkolinkki"

                    En ->
                        "Copy grid link"
                )
                (case lang of
                    Fi ->
                        "Kopioitu!"

                    En ->
                        "Copied!"
                )
                config.onCopyHostUrl
                "copy-host-url"
            ]
        , Html.a
            [ Attr.href hostUrl
            , Attr.target "_blank"
            , Attr.rel "noopener noreferrer"
            , Attr.attribute "data-testid" "open-host-grid"
            , Attr.style "min-height" "36px"
            , Attr.style "width" "100%"
            , Attr.style "display" "inline-flex"
            , Attr.style "align-items" "center"
            , Attr.style "justify-content" "center"
            , Attr.style "gap" "8px"
            , Attr.style "padding" "8px 14px"
            , Attr.style "border-radius" "6px"
            , Attr.style "font-weight" "600"
            , Attr.style "font-size" "12px"
            , Attr.style "text-decoration" "none"
            , Attr.style "border" ("1px solid " ++ Theme.borderDefault)
            , Attr.style "background" Theme.panelSurface
            , Attr.style "color" Theme.textPrimary
            , Attr.style "box-sizing" "border-box"
            ]
            [ Icon.feather "grid"
            , text
                (case lang of
                    Fi ->
                        "Avaa ruudukko"

                    En ->
                        "Open grid"
                )
            ]
        ]


viewParticipantQrCode : Language -> String -> Bool -> Html msg
viewParticipantQrCode lang url showQr =
    case QRCode.fromString url of
        Ok qrCode ->
            div
                [ Attr.attribute "data-testid" "participant-qr-container"
                , Attr.class
                    (if showQr then
                        ""

                     else
                        "qr-container-collapsed"
                    )
                , Attr.style "display" "flex"
                , Attr.style "flex-direction" "column"
                , Attr.style "align-items" "center"
                , Attr.style "gap" "8px"
                , Attr.style "margin" "8px 0"
                ]
                [ div
                    [ Attr.attribute "data-testid" "participant-qr-code"
                    , Attr.style "background" "#ffffff"
                    , Attr.style "padding" "16px"
                    , Attr.style "border-radius" "8px"
                    , Attr.style "display" "flex"
                    , Attr.style "align-items" "center"
                    , Attr.style "justify-content" "center"
                    , Attr.style "box-shadow" "0 2px 6px rgba(0, 0, 0, 0.15)"
                    , Attr.style "width" "180px"
                    , Attr.style "height" "180px"
                    , Attr.style "box-sizing" "border-box"
                    ]
                    [ QRCode.toSvg
                        [ Svg.Attributes.width "100%"
                        , Svg.Attributes.height "100%"
                        ]
                        qrCode
                    ]
                , div
                    [ Attr.attribute "data-testid" "share-qr-hint"
                    , Attr.style "font-size" "11px"
                    , Attr.style "color" Theme.textMuted
                    , Attr.style "text-align" "center"
                    ]
                    [ text (I18n.shareScanQrHint lang) ]
                ]

        Err _ ->
            text ""


{-| The Competition panel: the settings and the create button, then (once the
server created it) the participant, spectator and host links.
-}
viewGameColumn : Language -> Config msg -> Model -> List (Html msg)
viewGameColumn lang config model =
    let
        build =
            { baseUrl = config.baseUrl
            , free = config.free
            , document = config.document
            , inventory = config.inventory
            }
    in
    viewGameSettings lang config build model
        :: (case model.gameCreated of
                Just created ->
                    [ viewGameLinkCard lang
                        config
                        { testId = "game-participant-card"
                        , title = localized lang "Osallistujan linkki" "Participant link"
                        , hint = localized lang "Jaa rakentajille. Jokainen laite saa yhden paikan." "Share with builders. Each device gets one seat."
                        , url = gameParticipantUrl config.baseUrl created.roomId
                        , qr = model.showQr
                        , open = Nothing
                        }
                    , viewGameLinkCard lang
                        config
                        { testId = "game-spectator-card"
                        , title = localized lang "Katsojan linkki" "Spectator link"
                        , hint = localized lang "Näyttää kaikkien rakennelmat. Turvallinen näyttää valkokankaalla." "Shows every build. Safe to put on a projector."
                        , url = gameSpectatorUrl config.baseUrl created.roomId
                        , qr = False
                        , open = Nothing
                        }
                    , if model.showHostLink then
                        viewGameLinkCard lang
                            config
                            { testId = "game-host-card"
                            , title = localized lang "Järjestäjän linkki – pidä salassa" "Host link – keep it secret"
                            , hint = localized lang "Avaa ruudukon järjestäjänä: aloita, lopeta ja poista osallistujia." "Opens the grid as host: start, end and remove participants."
                            , url = gameHostUrl config.baseUrl created
                            , qr = False
                            , open =
                                Just
                                    { label = localized lang "Avaa järjestäjän näkymä" "Open host view"
                                    , url = gameHostViewUrl config.baseUrl created.roomId
                                    }
                            }

                      else
                        button
                            [ Attr.type_ "button"
                            , Attr.attribute "data-testid" "game-show-host-link"
                            , Html.Events.onClick (config.toMsg ToggleHostLink)
                            , Attr.style "min-height" "36px"
                            , Attr.style "padding" "8px 14px"
                            , Attr.style "border-radius" "6px"
                            , Attr.style "font-size" "12px"
                            , Attr.style "font-weight" "600"
                            , Attr.style "border" ("1px solid " ++ Theme.borderDefault)
                            , Attr.style "background" Theme.panelSurface
                            , Attr.style "color" Theme.textPrimary
                            , Attr.style "cursor" "pointer"
                            ]
                            [ text (localized lang "Näytä isännän linkki (pidä salassa)" "Show host link (keep it secret)") ]
                    , button
                        [ Attr.type_ "button"
                        , Attr.attribute "data-testid" "game-new"
                        , Html.Events.onClick (config.toMsg ResetGame)
                        , Attr.style "min-height" "36px"
                        , Attr.style "padding" "8px 14px"
                        , Attr.style "border-radius" "6px"
                        , Attr.style "font-size" "12px"
                        , Attr.style "font-weight" "600"
                        , Attr.style "border" ("1px solid " ++ Theme.borderDefault)
                        , Attr.style "background" Theme.panelSurface
                        , Attr.style "color" Theme.textPrimary
                        , Attr.style "cursor" "pointer"
                        ]
                        [ text (localized lang "Uusi kisa" "New competition") ]
                    ]

                Nothing ->
                    []
           )


localized : Language -> String -> String -> String
localized lang fi en =
    case lang of
        Fi ->
            fi

        En ->
            en


viewGameLinkCard :
    Language
    -> Config msg
    -> { testId : String, title : String, hint : String, url : String, qr : Bool, open : Maybe { label : String, url : String } }
    -> Html msg
viewGameLinkCard lang config card =
    div
        [ Attr.attribute "data-testid" card.testId
        , Attr.style "display" "flex"
        , Attr.style "flex-direction" "column"
        , Attr.style "gap" "8px"
        , Attr.style "padding" "12px"
        , Attr.style "border-radius" "8px"
        , Attr.style "border" ("1px solid " ++ Theme.borderDefault)
        , Attr.style "background" Theme.panelSubtleBackground
        ]
        ((if card.qr && canGenerateQr card.url then
            [ viewParticipantQrCode lang card.url True ]

          else
            []
         )
            ++ [ div [ Attr.style "font-size" "13px", Attr.style "font-weight" "600", Attr.style "color" Theme.textPrimary ] [ text card.title ]
               , div [ Attr.style "font-size" "11px", Attr.style "color" Theme.textMuted, Attr.style "line-height" "1.3" ] [ text card.hint ]
               , div
                    [ Attr.style "display" "flex"
                    , Attr.style "gap" "6px"
                    , Attr.style "align-items" "center"
                    ]
                    [ Html.input
                        [ Attr.type_ "text"
                        , Attr.readonly True
                        , Attr.value card.url
                        , Attr.attribute "data-testid" (card.testId ++ "-url")
                        , Attr.style "flex" "1"
                        , Attr.style "min-width" "0"
                        , Attr.style "height" "34px"
                        , Attr.style "padding" "0 10px"
                        , Attr.style "border-radius" "6px"
                        , Attr.style "border" ("1px solid " ++ Theme.borderDefault)
                        , Attr.style "background" Theme.panelSurface
                        , Attr.style "color" Theme.textPrimary
                        , Attr.style "font-size" "11px"
                        , Attr.style "font-family" "monospace"
                        , Attr.style "box-sizing" "border-box"
                        ]
                        []
                    , viewSquareCopyButton False
                        (localized lang "Kopioi linkki" "Copy link")
                        (localized lang "Kopioitu!" "Copied!")
                        (config.onCopyText card.url)
                        (card.testId ++ "-copy")
                    ]
               ]
            ++ (case card.open of
                    Just open ->
                        [ Html.a
                            [ Attr.href open.url
                            , Attr.target "_blank"
                            , Attr.rel "noopener noreferrer"
                            , Attr.attribute "data-testid" (card.testId ++ "-open")
                            , Attr.style "min-height" "36px"
                            , Attr.style "display" "inline-flex"
                            , Attr.style "align-items" "center"
                            , Attr.style "justify-content" "center"
                            , Attr.style "gap" "8px"
                            , Attr.style "padding" "8px 14px"
                            , Attr.style "border-radius" "6px"
                            , Attr.style "font-weight" "600"
                            , Attr.style "font-size" "12px"
                            , Attr.style "text-decoration" "none"
                            , Attr.style "border" ("1px solid " ++ Theme.borderDefault)
                            , Attr.style "background" Theme.panelSurface
                            , Attr.style "color" Theme.textPrimary
                            ]
                            [ Icon.feather "grid", text open.label ]
                        ]

                    Nothing ->
                        []
               )
        )


viewGameSettings : Language -> Config msg -> Build -> Model -> Html msg
viewGameSettings lang config build model =
    let
        locked =
            model.gameCreated /= Nothing || model.gameCreating

        baseKinds =
            gameBaseKinds (buildFlags build)

        selectedBase =
            effectiveGameBase build model

        endsText =
            case ( gameSettings model, model.clock ) of
                ( Just settings, Just clock ) ->
                    let
                        startText =
                            BuildGame.clockText clock.zone settings.startAt

                        endText =
                            BuildGame.clockText clock.zone (BuildGame.endAt settings)

                        tomorrow =
                            settings.startAt - clock.now > 12 * 60 * 60000
                    in
                    case lang of
                        Fi ->
                            (if tomorrow then
                                "Huomenna "

                             else
                                ""
                            )
                                ++ "klo "
                                ++ startText
                                ++ "–"
                                ++ endText

                        En ->
                            (if tomorrow then
                                "Tomorrow "

                             else
                                ""
                            )
                                ++ startText
                                ++ "–"
                                ++ endText

                _ ->
                    ""
    in
    div
        [ Attr.attribute "data-testid" "game-settings"
        , Attr.style "display" "flex"
        , Attr.style "flex-direction" "column"
        , Attr.style "gap" "10px"
        , Attr.style "padding" "12px"
        , Attr.style "border-radius" "8px"
        , Attr.style "border" ("1px solid " ++ Theme.borderDefault)
        , Attr.style "background" Theme.panelSubtleBackground
        ]
        ([ div
            [ Attr.style "font-size" "13px"
            , Attr.style "font-weight" "600"
            , Attr.style "color" Theme.textPrimary
            ]
            [ text
                (case lang of
                    Fi ->
                        "Kisan asetukset"

                    En ->
                        "Competition settings"
                )
            ]
         , viewGameField
            (case lang of
                Fi ->
                    "Osallistujia enintään"

                En ->
                    "Max participants"
            )
            (Html.input
                (Attr.type_ "number"
                    :: Attr.min "1"
                    :: Attr.max (String.fromInt BuildGame.maxParticipantsLimit)
                    :: Attr.step "1"
                    :: Attr.attribute "inputmode" "numeric"
                    :: Attr.value (String.fromInt model.gameMaxParticipants)
                    :: Attr.attribute "data-testid" "game-max-participants"
                    :: Attr.disabled locked
                    :: Html.Events.onInput (config.toMsg << SetGameMaxParticipants)
                    :: gameInputStyle
                )
                []
            )
         , viewGameField
            (case lang of
                Fi ->
                    "Alkamisaika"

                En ->
                    "Start time"
            )
            (Html.input
                (Attr.type_ "time"
                    :: Attr.value model.gameStartTime
                    :: Attr.attribute "data-testid" "game-start-time"
                    :: Attr.disabled locked
                    :: Html.Events.onInput (config.toMsg << SetGameStartTime)
                    :: gameInputStyle
                )
                []
            )
         , viewGameField
            (case lang of
                Fi ->
                    "Rakennusaika (min)"

                En ->
                    "Building time (min)"
            )
            (Html.input
                (Attr.type_ "number"
                    :: Attr.min "1"
                    :: Attr.max (String.fromInt BuildGame.maxBuildMinutes)
                    :: Attr.step "1"
                    :: Attr.attribute "inputmode" "numeric"
                    :: Attr.value (String.fromInt model.gameBuildMinutes)
                    :: Attr.attribute "data-testid" "game-build-minutes"
                    :: Attr.disabled locked
                    :: Html.Events.onInput (config.toMsg << SetGameBuildMinutes)
                    :: gameInputStyle
                )
                []
            )
         ]
            ++ (if List.length baseKinds > 1 then
                    [ viewGameField
                        (case lang of
                            Fi ->
                                "Lähtötilanne"

                            En ->
                                "Starting point"
                        )
                        (Html.select
                            (Attr.attribute "data-testid" "game-base"
                                :: Attr.disabled locked
                                :: Html.Events.onInput
                                    (\v ->
                                        config.toMsg
                                            (SetGameBase
                                                (List.filter (\k -> kindToTestId k == v) baseKinds
                                                    |> List.head
                                                    |> Maybe.withDefault selectedBase
                                                )
                                            )
                                    )
                                :: gameInputStyle
                            )
                            (List.map
                                (\k ->
                                    Html.option
                                        [ Attr.value (kindToTestId k)
                                        , Attr.selected (k == selectedBase)
                                        ]
                                        [ text (Tuple.first (kindLabels lang k)) ]
                                )
                                baseKinds
                            )
                        )
                    ]

                else
                    []
               )
            ++ [ div
                    [ Attr.attribute "data-testid" "game-schedule"
                    , Attr.style "font-size" "11px"
                    , Attr.style "color" Theme.textMuted
                    , Attr.style "line-height" "1.3"
                    ]
                    [ text endsText ]
               ]
            ++ (if model.gameNeedsTotp && model.gameCreated == Nothing then
                    [ viewGameField (localized lang "Varmistuskoodi" "Verification code")
                        (Html.input
                            (Attr.type_ "text"
                                :: Attr.attribute "inputmode" "numeric"
                                :: Attr.attribute "autocomplete" "one-time-code"
                                :: Attr.attribute "pattern" "[0-9]{6}"
                                :: Attr.maxlength 6
                                :: Attr.placeholder "123456"
                                :: Attr.value model.gameTotp
                                :: Attr.disabled locked
                                :: Attr.attribute "data-testid" "game-totp"
                                :: Html.Events.onInput (config.toMsg << SetGameTotp)
                                :: gameInputStyle
                            )
                            []
                        )
                    ]

                else
                    []
               )
            ++ (case model.gameError of
                    Just code ->
                        [ div
                            [ Attr.attribute "data-testid" "game-error"
                            , Attr.attribute "role" "alert"
                            , Attr.style "font-size" "12px"
                            , Attr.style "color" "#b91c1c"
                            , Attr.style "line-height" "1.3"
                            ]
                            [ text (gameErrorText lang code) ]
                        ]

                    Nothing ->
                        []
               )
            ++ (if model.gameCreated == Nothing then
                    let
                        waitingForCode =
                            model.gameNeedsTotp && String.length model.gameTotp /= 6

                        problem =
                            gameStarterProblem lang build model

                        disabled =
                            model.gameCreating || model.clock == Nothing || waitingForCode || problem /= Nothing
                    in
                    (case problem of
                        Just hint ->
                            [ div
                                [ Attr.attribute "data-testid" "game-starter-problem"
                                , Attr.style "font-size" "12px"
                                , Attr.style "color" Theme.textMuted
                                , Attr.style "line-height" "1.3"
                                ]
                                [ text hint ]
                            ]

                        Nothing ->
                            []
                    )
                        ++ [ button
                                [ Attr.type_ "button"
                                , Attr.attribute "data-testid" "game-create"
                                , Attr.disabled disabled
                                , Html.Events.onClick config.onCreateCompetition
                                , Attr.style "min-height" "40px"
                                , Attr.style "padding" "8px 14px"
                                , Attr.style "border-radius" "6px"
                                , Attr.style "border" "none"
                                , Attr.style "font-size" "14px"
                                , Attr.style "font-weight" "700"
                                , Attr.style "background" "var(--color-brand)"
                                , Attr.style "color" "var(--color-text-on-dark)"
                                , Attr.style "cursor"
                                    (if disabled then
                                        "default"

                                     else
                                        "pointer"
                                    )
                                , Attr.style "opacity"
                                    (if disabled then
                                        "0.6"

                                     else
                                        "1"
                                    )
                                ]
                                [ text
                                    (if model.gameCreating then
                                        localized lang "Luodaan kisaa…" "Creating…"

                                     else
                                        localized lang "Luo kisa" "Create competition"
                                    )
                                ]
                           ]

                else
                    []
               )
        )


viewGameField : String -> Html msg -> Html msg
viewGameField label control =
    Html.label
        [ Attr.style "display" "flex"
        , Attr.style "align-items" "center"
        , Attr.style "justify-content" "space-between"
        , Attr.style "gap" "10px"
        , Attr.style "font-size" "12px"
        , Attr.style "color" Theme.textPrimary
        ]
        [ text label, control ]


gameInputStyle : List (Html.Attribute msg)
gameInputStyle =
    [ Attr.style "width" "8.5rem"
    , Attr.style "height" "34px"
    , Attr.style "padding" "0 8px"
    , Attr.style "border-radius" "6px"
    , Attr.style "border" ("1px solid " ++ Theme.borderDefault)
    , Attr.style "background" Theme.panelSurface
    , Attr.style "color" Theme.textPrimary
    , Attr.style "font-size" "13px"
    , Attr.style "box-sizing" "border-box"
    ]
