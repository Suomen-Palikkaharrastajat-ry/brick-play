module CompetitionPayloadTest exposing (builders, suite)

{-| Shared competition payload fixtures (plan `docs/plans/competition-mode.md` §4.3).

`tests/fixtures/competition-payloads.json` is the canonical list of payloads the
brick-play client and the notes/signaling `CompetitionRoom` must agree on;
`scripts/gen-competition-fixtures.mjs` turns it into `CompetitionFixtures` (Elm
cannot read files). Every payload that is not raw is re-built here from a
document through `Link` / `Studio.HashPayload`, and the test asserts that

  - the encoder still writes exactly the fixture bytes, and
  - decoding the fixture gives the `decoded` summary the server side expects
    (mode, kit, glued placements with their rotation, loose counts, submodels
    and the server-counted `bricks`).

The `*-reencoded` payloads are a decode → re-encode round trip of a starter, as
a participant's client sends it back; they prove (with the JS reference check in
`tests/competition-fixtures.test.mjs`) how stable glued rotations are.

-}

import Array
import Base64
import CompetitionFixtures exposing (Fixture)
import Dict exposing (Dict)
import Expect
import Json.Decode as Decode exposing (Decoder)
import LDraw.Document as Document exposing (Document)
import Link
import Math.Matrix4 as Mat4 exposing (Mat4)
import Math.Vector3 as Vec3 exposing (vec3)
import Set
import ShareModal
import Studio.HashPayload as HashPayload exposing (KitItem, Mat3Record)
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "Competition payload fixtures"
        [ test "every built payload has a fixture and every fixture is built or raw" <|
            \_ ->
                Expect.equal
                    (List.map Tuple.first builders |> List.sort)
                    (CompetitionFixtures.fixtures
                        |> List.filter (not << .raw)
                        |> List.map .name
                        |> List.sort
                    )
        , test "every case names known payloads" <|
            \_ ->
                let
                    names =
                        List.map .name CompetitionFixtures.fixtures
                in
                CompetitionFixtures.cases
                    |> List.filter (\c -> not (List.member c.starter names && List.member c.build names))
                    |> List.map .name
                    |> Expect.equal []
        , describe "encoder writes the fixture bytes" (List.map encodeTest builders)
        , describe "decoder reads the fixture summary"
            (CompetitionFixtures.fixtures
                |> List.filter (\f -> f.decoded /= "null")
                |> List.map decodeTest
            )
        , describe "rotation round trip"
            [ test "a quaternion starter decodes and re-encodes to the same bytes" <|
                \_ ->
                    Expect.equal
                        (Just (bytesOf "rot-quaternion-reencoded"))
                        (reencode (bytesOf "rot-quaternion-glued"))
            , test "a yaw starter re-encodes as quaternions (the encoder never writes yaw)" <|
                \_ ->
                    Expect.equal
                        (Just (bytesOf "rot-yaw-reencoded"))
                        (reencode (bytesOf "rot-yaw-glued"))
            , test "orthogonal placements round-trip exactly" <|
                \_ ->
                    Expect.equal (Just (bytesOf "rot-orthogonal-glued"))
                        (reencode (bytesOf "rot-orthogonal-glued"))
            ]
        , test "a prepared set starter has no loose submodel reference" <|
            \_ ->
                let
                    prepared =
                        ShareModal.gameStarterDocument True groupedPartialDoc

                    looseReferences d =
                        Document.placements d
                            |> List.filter (\p -> Document.isSubmodelReference p d && not (Document.isPlacementGlued p.id d))
                            |> List.length
                in
                Expect.equal ( 1, 0, 2 )
                    ( looseReferences groupedPartialDoc
                    , looseReferences prepared
                    , List.length (Document.placements prepared) - List.length baseGlued
                    )
        , describe "raw payloads"
            [ test "bad magic and truncated bytes do not decode" <|
                \_ ->
                    [ "malformed-bad-magic", "malformed-truncated" ]
                        |> List.map (\name -> HashPayload.decodeBytes (bytesOf name) == Nothing)
                        |> Expect.equal [ True, True ]
            ]
        ]



-- ── Builders ──────────────────────────────────────────────────────────────────


{-| Every non-raw fixture, built from a document.
-}
builders : List ( String, List Int )
builders =
    [ ( "free-empty", Link.freePayload Document.empty )
    , ( "free-glued-loose", Link.freePayload freeGluedLooseDoc )
    , ( "set-base", Link.setSharePayload baseDoc setKit )
    , ( "set-partial", Link.partialSetPayload partialDoc setKit )
    , ( "set-partial-over", Link.partialSetPayload (withLoose [ loose "3001.dat" 4 ( 60, -8, 0 ), loose "3001.dat" 4 ( 60, -32, 0 ) ] partialDoc) setKit )
    , ( "set-within-kit", Link.partialSetPayload withinKitDoc setKit )
    , ( "set-exactly-kit", Link.partialSetPayload exactlyKitDoc setKit )
    , ( "set-one-too-many", Link.partialSetPayload (withLoose [ loose "3001.dat" 4 ( 100, -8, 0 ) ] exactlyKitDoc) setKit )
    , ( "set-foreign-part", Link.partialSetPayload (withLoose [ loose "3004.dat" 4 ( 100, -8, 0 ) ] withinKitDoc) setKit )
    , ( "set-foreign-colour", Link.partialSetPayload (withLoose [ loose "3001.dat" 1 ( 100, -8, 0 ) ] withinKitDoc) setKit )
    , ( "set-moved-glued", Link.partialSetPayload (withinKitOn movedBaseDoc) setKit )
    , ( "set-removed-glued", Link.partialSetPayload (withinKitOn removedBaseDoc) setKit )
    , ( "set-kit-edited", Link.partialSetPayload withinKitDoc (List.map (\item -> { item | count = item.count + 3 }) setKit) )
    , ( "set-mode-free", Link.freePayload withinKitDoc )
    , ( "rot-orthogonal-glued", Link.setSharePayload orthogonalDoc [ { part = "3001.dat", color = 4, count = 1 } ] )
    , ( "rot-quaternion-glued", Link.setSharePayload quaternionDoc [ { part = "3001.dat", color = 4, count = 1 } ] )
    , ( "rot-quaternion-reencoded", reencode (Link.setSharePayload quaternionDoc [ { part = "3001.dat", color = 4, count = 1 } ]) |> Maybe.withDefault [] )
    , ( "rot-yaw-glued", yawPayload )
    , ( "rot-yaw-reencoded", reencode yawPayload |> Maybe.withDefault [] )
    , ( "submodel-glued-ref", Link.setSharePayload submodelDoc submodelKit )
    , ( "submodel-within-kit", Link.partialSetPayload (withLoose [ loose "3001.dat" 4 ( 0, -48, 0 ) ] submodelDoc) submodelKit )
    , ( "submodel-unglued-ref", Link.partialSetPayload (withLoose [ loose "wall.ldr" 16 ( 80, -24, 0 ) ] submodelDoc) submodelKit )
    , ( "submodel-non-ascii", Link.setSharePayload nonAsciiDoc submodelKit )
    , ( "set-grouped-partial-board", Link.partialSetPayload groupedPartialDoc setKit )
    , ( "set-grouped-partial-starter", Link.partialSetPayload (ShareModal.gameStarterDocument True groupedPartialDoc) setKit )
    , ( "set-empty-kit", Link.fixedModelPayload baseDoc )
    , ( "too-many-parts", Link.freePayload (withLoose (List.repeat 3001 (loose "3024.dat" 15 ( 0, 0, 0 ))) Document.empty) )
    ]


{-| Decode a payload and encode it again, as a participant's client does.
-}
reencode : List Int -> Maybe (List Int)
reencode bytes =
    HashPayload.decodeBytes bytes
        |> Maybe.map HashPayload.encodeBytes


type alias Spec =
    { part : String
    , color : Int
    , matrix : Mat4
    }


at : Mat3Record -> ( Float, Float, Float ) -> Mat4
at r ( x, y, z ) =
    Mat4.fromRecord
        { m11 = r.m11
        , m12 = r.m12
        , m13 = r.m13
        , m14 = x
        , m21 = r.m21
        , m22 = r.m22
        , m23 = r.m23
        , m24 = y
        , m31 = r.m31
        , m32 = r.m32
        , m33 = r.m33
        , m34 = z
        , m41 = 0
        , m42 = 0
        , m43 = 0
        , m44 = 1
        }


orientation : Int -> Mat3Record
orientation index =
    Array.get index HashPayload.canonicalOrientations
        |> Maybe.withDefault identityRecord


identityRecord : Mat3Record
identityRecord =
    { m11 = 1, m12 = 0, m13 = 0, m21 = 0, m22 = 1, m23 = 0, m31 = 0, m32 = 0, m33 = 1 }


loose : String -> Int -> ( Float, Float, Float ) -> Spec
loose part color pos =
    { part = part, color = color, matrix = at identityRecord pos }


rotated : Float -> ( Float, Float, Float ) -> String -> Int -> ( Float, Float, Float ) -> Spec
rotated degrees ( ax, ay, az ) part color ( x, y, z ) =
    { part = part
    , color = color
    , matrix = Mat4.mul (Mat4.makeTranslate (vec3 x y z)) (Mat4.makeRotate (degrees * pi / 180) (Vec3.normalize (vec3 ax ay az)))
    }


addAll : String -> Bool -> List Spec -> Document -> Document
addAll submodel glued specs doc =
    List.foldl
        (\spec acc ->
            let
                ( next, id ) =
                    Document.addPlacement submodel spec acc
            in
            if glued then
                Document.setGlued True id next

            else
                next
        )
        doc
        specs


withGlued : List Spec -> Document -> Document
withGlued =
    addAll "" True


withLoose : List Spec -> Document -> Document
withLoose =
    addAll "" False


freeGluedLooseDoc : Document
freeGluedLooseDoc =
    Document.empty
        |> withGlued [ loose "3001.dat" 4 ( 0, 0, 0 ) ]
        |> withLoose [ loose "3003.dat" 1 ( 40, -24, 0 ), loose "3001.dat" 4 ( 0, -24, 20 ) ]


{-| A parts set's kit: three part/colour keys.
-}
setKit : List KitItem
setKit =
    [ { part = "3001.dat", color = 4, count = 2 }
    , { part = "3003.dat", color = 1, count = 3 }
    , { part = "3024.dat", color = 15, count = 4 }
    ]


baseGlued : List Spec
baseGlued =
    [ loose "3035.dat" 2 ( 0, 0, 0 )
    , { part = "3001.dat", color = 14, matrix = at (orientation 9) ( -20, -8, 30 ) }
    ]


baseDoc : Document
baseDoc =
    withGlued baseGlued Document.empty


movedBaseDoc : Document
movedBaseDoc =
    withGlued [ loose "3035.dat" 2 ( 0, 0, 0 ), { part = "3001.dat", color = 14, matrix = at (orientation 9) ( -20, -8, 50 ) } ] Document.empty


removedBaseDoc : Document
removedBaseDoc =
    withGlued [ loose "3035.dat" 2 ( 0, 0, 0 ) ] Document.empty


partialDoc : Document
partialDoc =
    baseDoc
        |> withLoose [ loose "3001.dat" 4 ( 20, -8, 0 ), loose "3003.dat" 1 ( -40, -8, 0 ) ]


withinKitOn : Document -> Document
withinKitOn =
    withLoose [ loose "3001.dat" 4 ( 20, -8, 0 ), loose "3024.dat" 15 ( 0, -32, 0 ), loose "3024.dat" 15 ( 20, -32, 0 ) ]


withinKitDoc : Document
withinKitDoc =
    withinKitOn baseDoc


exactlyKitDoc : Document
exactlyKitDoc =
    baseDoc
        |> withLoose
            [ loose "3001.dat" 4 ( 20, -8, 0 )
            , loose "3001.dat" 4 ( 20, -32, 0 )
            , loose "3003.dat" 1 ( -40, -8, 0 )
            , loose "3003.dat" 1 ( -40, -32, 0 )
            , loose "3003.dat" 1 ( -40, -56, 0 )
            , loose "3024.dat" 15 ( 60, -8, 0 )
            , loose "3024.dat" 15 ( 60, -16, 0 )
            , loose "3024.dat" 15 ( 60, -24, 0 )
            , loose "3024.dat" 15 ( 60, -32, 0 )
            ]


orthogonalDoc : Document
orthogonalDoc =
    Document.empty
        |> withGlued
            [ { part = "3001.dat", color = 4, matrix = at (orientation 1) ( 10, -24, 30 ) }
            , { part = "3001.dat", color = 4, matrix = at (orientation 8) ( -10, -48, 30 ) }
            , { part = "3001.dat", color = 4, matrix = at (orientation 23) ( 0, -72, -30 ) }
            ]


{-| Glued parts turned by angles off the 24 orthogonal orientations, including a
half turn about a tilted axis (quaternion w = 0, where q and −q meet).
-}
quaternionDoc : Document
quaternionDoc =
    Document.empty
        |> withGlued
            [ rotated 30 ( 0, 1, 0 ) "3001.dat" 4 ( 0, -24, 0 )
            , rotated 45 ( 1, 1, 1 ) "3003.dat" 1 ( 40, -24, 0 )
            , rotated 17 ( 1, 0, 0 ) "3024.dat" 15 ( -40, -8, 0 )
            , rotated 180 ( 0.8660254, 0, 0.5 ) "3001.dat" 14 ( 0, -48, 40 )
            , rotated 200 ( 0.3, -0.5, 0.8 ) "3003.dat" 4 ( 0, -72, -40 )
            ]


{-| A parts set whose glued placements use mode 01 (orthogonal base + yaw), which
`HashPayload.encode` never writes: built byte by byte.
-}
yawPayload : List Int
yawPayload =
    [ 0x42, 0x46, 0x01, 0x07 ]
        -- parts: "3001", "3003"
        ++ [ 2, 4, 0x33, 0x30, 0x30, 0x31, 4, 0x33, 0x30, 0x30, 0x33 ]
        -- colours: 4, 1
        ++ [ 2, 4, 0, 1, 0 ]
        -- glued: 2 placements
        ++ [ 2, 0 ]
        -- 3001/4, base 0 + yaw 30.00° = 3000, at (0, -24, 0)
        ++ [ 0, 0, 0x40, 0xB8, 0x0B, 0, 47, 0 ]
        -- 3003/1, base 4 + yaw 123.45° = 12345, at (40, -48, 10) (deltas 40, -24, 10)
        ++ [ 1, 1, 0x44, 0x39, 0x30, 80, 47, 20 ]
        -- loose: none
        ++ [ 0, 0 ]
        -- kit: 3001/4 × 2
        ++ [ 1, 0, 0, 2 ]


submodelKit : List KitItem
submodelKit =
    [ { part = "3001.dat", color = 4, count = 2 } ]


{-| A glued reference to a submodel whose own parts are glued, plus a glued plate.
-}
submodelDoc : Document
submodelDoc =
    let
        twoFiles =
            { submodels = [ { name = "main.ldr", entries = [] }, { name = "wall.ldr", entries = [] } ]
            , nextId = 1
            , touched = Set.empty
            }
    in
    twoFiles
        |> addAll "main.ldr" True [ loose "3035.dat" 2 ( 0, 0, 0 ), loose "wall.ldr" 16 ( 0, -8, 0 ) ]
        |> addAll "wall.ldr" True [ loose "3001.dat" 1 ( 0, 0, 0 ), loose "3001.dat" 1 ( 0, -24, 0 ) ]
        |> Document.clearTouched


{-| A glued reference to a submodel with a non-ASCII name (UTF-8 on the wire).
-}
nonAsciiDoc : Document
nonAsciiDoc =
    let
        twoFiles =
            { submodels = [ { name = "main.ldr", entries = [] }, { name = "Talo ä.ldr", entries = [] } ]
            , nextId = 1
            , touched = Set.empty
            }
    in
    twoFiles
        |> addAll "main.ldr" True [ loose "Talo ä.ldr" 16 ( 0, -8, 0 ) ]
        |> addAll "Talo ä.ldr" True [ loose "3001.dat" 1 ( 0, 0, 0 ) ]
        |> Document.clearTouched


{-| A partially built set whose loose parts were grouped: the group is a loose
submodel reference, which a set build may not hold.
-}
groupedPartialDoc : Document
groupedPartialDoc =
    let
        withLooseParts =
            partialDoc

        looseIds =
            Document.placements withLooseParts
                |> List.filter (\p -> not (Document.isGlued p.id withLooseParts))
                |> List.map .id
    in
    Document.groupIntoSubmodel "group" looseIds withLooseParts
        |> Document.clearTouched



-- ── Checks ────────────────────────────────────────────────────────────────────


bytesOf : String -> List Int
bytesOf name =
    CompetitionFixtures.fixtures
        |> List.filter (\f -> f.name == name)
        |> List.head
        |> Maybe.andThen (\f -> Base64.toBytes f.b64)
        |> Maybe.map HashPayload.bytesToList
        |> Maybe.withDefault []


encodeTest : ( String, List Int ) -> Test
encodeTest ( name, bytes ) =
    test name <|
        \_ ->
            Expect.equal (Just (bytesOf name)) (Just bytes)


decodeTest : Fixture -> Test
decodeTest fixture =
    test fixture.name <|
        \_ ->
            case ( Decode.decodeString summaryDecoder fixture.decoded, HashPayload.decodeBytes (bytesOf fixture.name) ) of
                ( Ok expected, Just payload ) ->
                    checkSummary expected payload

                ( Err err, _ ) ->
                    Expect.fail ("bad summary JSON: " ++ Decode.errorToString err)

                ( _, Nothing ) ->
                    Expect.fail "fixture bytes do not decode"


type alias Summary =
    { mode : String
    , kit : Maybe (List KitItem)
    , glued : List PlacementSummary
    , looseCounts : Dict String Int
    , submodels : List SubmodelSummary
    , bricks : Int
    }


type alias SubmodelSummary =
    { name : String
    , glued : List PlacementSummary
    , looseCounts : Dict String Int
    }


type alias PlacementSummary =
    { part : String
    , color : Int
    , rot : Rot
    , x : Int
    , y : Int
    , z : Int
    }


type alias Rot =
    { mode : Int
    , base : Int
    , yaw : Maybe Int
    , q : Maybe (List Int)
    }


summaryDecoder : Decoder Summary
summaryDecoder =
    Decode.map6 Summary
        (Decode.field "mode" Decode.string)
        (Decode.field "kit"
            (Decode.nullable
                (Decode.list
                    (Decode.map3 KitItem
                        (Decode.field "part" Decode.string)
                        (Decode.field "color" Decode.int)
                        (Decode.field "count" Decode.int)
                    )
                )
            )
        )
        (Decode.field "glued" (Decode.list placementDecoder))
        (Decode.field "looseCounts" (Decode.dict Decode.int))
        (Decode.field "submodels"
            (Decode.list
                (Decode.map3 SubmodelSummary
                    (Decode.field "name" Decode.string)
                    (Decode.field "glued" (Decode.list placementDecoder))
                    (Decode.field "looseCounts" (Decode.dict Decode.int))
                )
            )
        )
        (Decode.field "bricks" Decode.int)


placementDecoder : Decoder PlacementSummary
placementDecoder =
    Decode.map6 PlacementSummary
        (Decode.field "part" Decode.string)
        (Decode.field "color" Decode.int)
        (Decode.field "rot"
            (Decode.map4 Rot
                (Decode.field "mode" Decode.int)
                (Decode.field "base" Decode.int)
                (Decode.maybe (Decode.field "yaw" Decode.int))
                (Decode.maybe (Decode.field "q" (Decode.list Decode.int)))
            )
        )
        (Decode.field "x" Decode.int)
        (Decode.field "y" Decode.int)
        (Decode.field "z" Decode.int)


checkSummary : Summary -> HashPayload.Payload -> Expect.Expectation
checkSummary expected payload =
    let
        doc =
            payload.document

        submodels =
            List.drop 1 doc.submodels

        mainName =
            if List.isEmpty submodels then
                ""

            else
                "main.ldr"

        allPlacements =
            Document.placements doc
                |> List.filter (\p -> not (Document.isSubmodelReference p doc))
    in
    Expect.all
        [ \_ ->
            Expect.equal expected.mode
                (if payload.mode == HashPayload.Puzzle then
                    "puzzle"

                 else
                    "free"
                )
        , \_ -> Expect.equal expected.kit payload.kit
        , \_ -> checkPlacements expected.glued (gluedIn mainName doc)
        , \_ -> Expect.equal expected.looseCounts (looseCountsIn mainName doc)
        , \_ -> Expect.equal (List.map .name expected.submodels) (List.map .name submodels)
        , \_ ->
            Expect.all
                ((\_ -> Expect.pass)
                    :: List.map
                        (\sub _ ->
                            Expect.all
                                [ \_ -> checkPlacements sub.glued (gluedIn sub.name doc)
                                , \_ -> Expect.equal sub.looseCounts (looseCountsIn sub.name doc)
                                ]
                                ()
                        )
                        expected.submodels
                )
                ()
        , \_ -> Expect.equal expected.bricks (List.length allPlacements)
        ]
        ()


gluedIn : String -> Document -> List Document.Placement
gluedIn name doc =
    let
        glued =
            Document.gluedIds doc
    in
    placementsIn name doc
        |> List.filter (\p -> Set.member p.id glued)


placementsIn : String -> Document -> List Document.Placement
placementsIn name doc =
    if name == "" then
        Document.mainPlacements doc

    else
        Document.placementsOf name doc


looseCountsIn : String -> Document -> Dict String Int
looseCountsIn name doc =
    let
        glued =
            Document.gluedIds doc
    in
    placementsIn name doc
        |> List.filter (\p -> not (Set.member p.id glued))
        |> List.foldl
            (\p acc ->
                Dict.update (String.toLower p.part ++ ":" ++ String.fromInt p.color)
                    (Maybe.withDefault 0 >> (+) 1 >> Just)
                    acc
            )
            Dict.empty


checkPlacements : List PlacementSummary -> List Document.Placement -> Expect.Expectation
checkPlacements expected actual =
    if List.length expected /= List.length actual then
        Expect.equal (List.length expected) (List.length actual)

    else
        Expect.all
            ((\_ -> Expect.pass)
                :: List.map2
                    (\e a _ ->
                        let
                            r =
                                Mat4.toRecord a.matrix

                            m =
                                rotMatrix e.rot

                            close u v =
                                abs (u - v) < 1.0e-9
                        in
                        Expect.equal
                            ( ( e.part, e.color ), ( e.x, e.y, e.z ), True )
                            ( ( String.toLower a.part, a.color )
                            , ( round r.m14, round r.m24, round r.m34 )
                            , close m.m11 r.m11
                                && close m.m12 r.m12
                                && close m.m13 r.m13
                                && close m.m21 r.m21
                                && close m.m22 r.m22
                                && close m.m23 r.m23
                                && close m.m31 r.m31
                                && close m.m32 r.m32
                                && close m.m33 r.m33
                            )
                    )
                    expected
                    actual
            )
            ()


{-| The rotation a summary's `rot` stands for, by the wire format's rules.
-}
rotMatrix : Rot -> Mat3Record
rotMatrix rot =
    case ( rot.mode, rot.yaw, rot.q ) of
        ( 1, Just yaw, _ ) ->
            let
                b =
                    orientation rot.base

                rad =
                    (toFloat yaw / 100.0) * pi / 180.0

                c =
                    cos rad

                s =
                    sin rad
            in
            { m11 = b.m11 * c - b.m13 * s
            , m12 = b.m12
            , m13 = b.m11 * s + b.m13 * c
            , m21 = b.m21 * c - b.m23 * s
            , m22 = b.m22
            , m23 = b.m21 * s + b.m23 * c
            , m31 = b.m31 * c - b.m33 * s
            , m32 = b.m32
            , m33 = b.m31 * s + b.m33 * c
            }

        ( 2, _, Just [ ix, iy, iz ] ) ->
            let
                qx =
                    toFloat ix / 32767.0

                qy =
                    toFloat iy / 32767.0

                qz =
                    toFloat iz / 32767.0

                qw =
                    sqrt (max 0.0 (1.0 - (qx * qx + qy * qy + qz * qz)))
            in
            { m11 = 1 - 2 * (qy * qy + qz * qz)
            , m12 = 2 * (qx * qy - qz * qw)
            , m13 = 2 * (qx * qz + qy * qw)
            , m21 = 2 * (qx * qy + qz * qw)
            , m22 = 1 - 2 * (qx * qx + qz * qz)
            , m23 = 2 * (qy * qz - qx * qw)
            , m31 = 2 * (qx * qz - qy * qw)
            , m32 = 2 * (qy * qz + qx * qw)
            , m33 = 1 - 2 * (qx * qx + qy * qy)
            }

        _ ->
            orientation rot.base
