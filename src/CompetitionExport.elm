module CompetitionExport exposing
    ( Entry, toMpd
    , subfileName, mainFileName, fileLabel, gap
    )

{-| Competition export (phase 2 F4, `docs/plans/competition-phase2.md` §5.2):
every seat's final build in one `.mpd`. Each build becomes one flattened
subfile (no submodels inside, so names can't clash), and the main model places
the subfiles on a square grid, each build centred in its cell.

@docs Entry, toMpd
@docs subfileName, mainFileName, fileLabel, gap

-}

import LDraw.Document as Document
import LDraw.Types exposing (LDrawLine(..))
import LDraw.Writer
import Math.Matrix4 as Mat4
import Studio.HashPayload as HashPayload


{-| One seat's build: the label is the name as this browser shows it.
-}
type alias Entry =
    { seat : Int
    , label : String
    , bytes : List Int
    }


{-| Space between neighbouring builds, in LDU, on top of the widest build's
extent (by placement origins).
-}
gap : Float
gap =
    120


{-| The main model's file name for a room (`kisa-k7p2x4q.ldr`).
-}
mainFileName : String -> String
mainFileName room =
    "kisa-" ++ fileLabel room ++ ".ldr"


{-| A seat's subfile name: the seat number (so it is unique) and the ASCII
label, e.g. `03-aino.ldr`.
-}
subfileName : Int -> String -> String
subfileName seat label =
    String.padLeft 2 '0' (String.fromInt seat) ++ "-" ++ fileLabel label ++ ".ldr"


{-| A name as a portable LDraw file name part: lower case ASCII letters and
digits, `ä`/`å` → `a`, `ö` → `o` (and other common accented letters to
their base letter), every other run of characters → one `_`,
at most 24 characters; `build` when nothing is left.
-}
fileLabel : String -> String
fileLabel raw =
    let
        mapped =
            raw
                |> String.toLower
                |> String.toList
                |> List.map asciiChar
                |> String.fromList

        collapsed =
            mapped
                |> String.split "_"
                |> List.filter (not << String.isEmpty)
                |> String.join "_"
                |> String.left 24
                |> trimUnderscores
    in
    if String.isEmpty collapsed then
        "build"

    else
        collapsed


trimUnderscores : String -> String
trimUnderscores s =
    if String.endsWith "_" s then
        trimUnderscores (String.dropRight 1 s)

    else
        s


asciiChar : Char -> Char
asciiChar c =
    if Char.isDigit c || (Char.isLower c && Char.toCode c < 128) then
        c

    else if String.contains (String.fromChar c) "äåáàâã" then
        'a'

    else if String.contains (String.fromChar c) "öóòôõø" then
        'o'

    else if String.contains (String.fromChar c) "éèêë" then
        'e'

    else if String.contains (String.fromChar c) "üúùû" then
        'u'

    else if String.contains (String.fromChar c) "íìîï" then
        'i'

    else if c == 'š' then
        's'

    else if c == 'ž' then
        'z'

    else if c == 'ñ' then
        'n'

    else
        '_'


{-| One printable line of a label (control characters become spaces). A
label that would read as an LDraw meta command (`0 NOFILE`, `0 FILE x`,
`0 STEP`, `0 !LDRAW_ORG`, `0 Name: x`, …) becomes a `//` comment, so a
participant's name can't end a subfile early or start a new one.
-}
commentText : String -> String
commentText label =
    let
        printable =
            label
                |> String.map
                    (\c ->
                        if Char.toCode c < 0x20 || Char.toCode c == 0x7F then
                            ' '

                        else
                            c
                    )
                |> String.trim

        firstWord =
            printable
                |> String.words
                |> List.head
                |> Maybe.withDefault ""
                |> String.toUpper
    in
    if
        List.member firstWord metaKeywords
            || List.any (\k -> String.startsWith k firstWord) [ "NAME:", "AUTHOR:", "!" ]
    then
        "// " ++ printable

    else
        printable


{-| First words of `0` lines that LDraw tools read as commands, not as a title.
-}
metaKeywords : List String
metaKeywords =
    [ "FILE", "NOFILE", "STEP", "PAUSE", "CLEAR", "SAVE", "WRITE", "PRINT", "BFC", "ROTSTEP", "GHOST", "MLCAD", "LPUB", "LDCAD", "LEOCAD", "BUFEXCHG" ]


type alias Build =
    { name : String
    , label : String
    , lines : List LDrawLine
    , centreX : Float
    , centreZ : Float
    , extent : Float
    }


buildOf : Entry -> Maybe Build
buildOf entry =
    let
        lines =
            HashPayload.decodeBytes entry.bytes
                |> Maybe.map (.document >> Document.flattenedLines)
                |> Maybe.withDefault []

        origins =
            List.filterMap
                (\line ->
                    case line of
                        SubFileRef ref ->
                            let
                                m =
                                    Mat4.toRecord ref.transform
                            in
                            Just ( m.m14, m.m34 )

                        _ ->
                            Nothing
                )
                lines

        span values =
            ( List.minimum values |> Maybe.withDefault 0, List.maximum values |> Maybe.withDefault 0 )

        ( minX, maxX ) =
            span (List.map Tuple.first origins)

        ( minZ, maxZ ) =
            span (List.map Tuple.second origins)
    in
    if List.isEmpty origins then
        Nothing

    else
        Just
            { name = subfileName entry.seat entry.label
            , label = commentText entry.label
            , lines = lines
            , centreX = (minX + maxX) / 2
            , centreZ = (minZ + maxZ) / 2
            , extent = max (maxX - minX) (maxZ - minZ)
            }


header : String -> String -> String -> List String
header name title room =
    [ "0 FILE " ++ name
    , "0 " ++ title
    , "0 Name: " ++ name
    , "0 Author: Palikkakisa " ++ room
    ]


{-| The whole competition as `.mpd` text: the main model `kisa-<room>.ldr`
references one subfile per build on a `ceil (sqrt n)` column grid (step = the
widest build + `gap`). Seats without a build, or whose build doesn't decode,
are skipped.
-}
toMpd : { title : String, room : String, entries : List Entry } -> String
toMpd { title, room, entries } =
    let
        builds =
            List.filterMap buildOf entries

        count =
            List.length builds

        cols =
            max 1 (ceiling (sqrt (toFloat count)))

        step =
            (List.map .extent builds |> List.maximum |> Maybe.withDefault 0) + gap

        reference index build =
            let
                x =
                    toFloat (modBy cols index) * step - build.centreX

                z =
                    toFloat (index // cols) * step - build.centreZ
            in
            SubFileRef
                { color = 16
                , transform = Mat4.makeTranslate3 (toFloat (round x)) 0 (toFloat (round z))
                , file = build.name
                }

        mainLines =
            header (mainFileName room) (commentText title) room
                ++ [ LDraw.Writer.writeLines (List.indexedMap reference builds) ]

        subfile build =
            header build.name build.label room
                ++ [ LDraw.Writer.writeLines build.lines ]
    in
    (mainLines :: List.map subfile builds)
        |> List.map (List.filter (not << String.isEmpty) >> String.join "\n")
        |> String.join "\n"
        |> (\text -> text ++ "\n")
