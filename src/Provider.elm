module Provider exposing (Provider, Selection(..), choose, decodeField, display, encodeMaybe, resolve, withDefault)

import Json.Decode as Decode
import Json.Encode as Encode


type alias Provider =
    { id : String
    , name : String
    }


type Selection
    = Unselected
    | Existing Provider
    | New String


withDefault : List Provider -> Selection -> Selection
withDefault providers selection =
    case ( validateSelection providers selection, providers ) of
        ( Unselected, [ only ] ) ->
            Existing only

        ( current, _ ) ->
            current


validateSelection : List Provider -> Selection -> Selection
validateSelection providers selection =
    case selection of
        Existing selected ->
            findById providers selected.id
                |> Maybe.map Existing
                |> Maybe.withDefault Unselected

        _ ->
            selection


choose : List Provider -> String -> Selection
choose providers value =
    if value == "new" then
        New ""

    else
        findById providers value
            |> Maybe.map Existing
            |> Maybe.withDefault Unselected


findById : List Provider -> String -> Maybe Provider
findById providers providerId =
    providers |> List.filter (\provider -> provider.id == providerId) |> List.head


resolve : String -> List Provider -> Selection -> Maybe Provider
resolve newId providers selection =
    case withDefault providers selection of
        Unselected ->
            Nothing

        Existing selected ->
            Just selected

        New name ->
            let
                trimmed : String
                trimmed =
                    String.trim name
            in
            if trimmed == "" then
                Nothing

            else
                providers
                    |> List.filter (\provider -> String.toLower provider.name == String.toLower trimmed)
                    |> List.head
                    |> Maybe.withDefault { id = newId, name = trimmed }
                    |> Just


display : Maybe Provider -> String
display provider =
    provider |> Maybe.map .name |> Maybe.withDefault "Sin proveedor"


decodeField : Decode.Decoder (Maybe Provider)
decodeField =
    Decode.maybe
        (Decode.field "provider"
            (Decode.map2 Provider (Decode.field "id" Decode.string) (Decode.field "name" Decode.string))
        )


encodeMaybe : Maybe Provider -> Encode.Value
encodeMaybe provider =
    case provider of
        Nothing ->
            Encode.null

        Just value ->
            Encode.object [ ( "id", Encode.string value.id ), ( "name", Encode.string value.name ) ]
