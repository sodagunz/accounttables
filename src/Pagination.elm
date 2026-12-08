module Pagination exposing (Navigation, State, initial, monthOptions, monthWindow, rowsInMonth, slice)

import Accounting exposing (FilterWindow(..))
import Set


type alias State =
    { month : Maybe String
    , page : Int
    }


type alias Navigation =
    { month : String
    , months : List String
    , page : Int
    , pageCount : Int
    , firstRow : Int
    , lastRow : Int
    , rowCount : Int
    }


initial : State
initial =
    { month = Nothing, page = 1 }


pageSize : Int
pageSize =
    50


monthOf : String -> String
monthOf =
    String.left 7


monthOptions : List String -> List String
monthOptions dates =
    dates |> List.map monthOf |> Set.fromList |> Set.toList |> List.reverse


monthWindow : String -> List String -> { months : List String, newer : Maybe String, older : Maybe String }
monthWindow current months =
    let
        currentIndex : Int
        currentIndex =
            months
                |> List.indexedMap Tuple.pair
                |> List.filter (\( _, month ) -> month == current)
                |> List.head
                |> Maybe.map Tuple.first
                |> Maybe.withDefault 0

        limit : Int
        limit =
            4

        start : Int
        start =
            clamp 0 (max 0 (List.length months - limit)) (currentIndex - 1)
    in
    { months = months |> List.drop start |> List.take limit
    , newer =
        if currentIndex == 0 then
            Nothing

        else
            months |> List.drop (currentIndex - 1) |> List.head
    , older = months |> List.drop (currentIndex + 1) |> List.head
    }


rowsInMonth : FilterWindow -> List String -> State -> (a -> String) -> List a -> List a
rowsInMonth filterWindow months state dateOf rows =
    case selectedMonth filterWindow months state of
        Just month ->
            List.filter (\row -> monthOf (dateOf row) == month) rows

        Nothing ->
            rows


slice : FilterWindow -> List String -> State -> (a -> String) -> List a -> ( List a, Maybe Navigation )
slice filterWindow months state dateOf rows =
    case selectedMonth filterWindow months state of
        Nothing ->
            ( rows, Nothing )

        Just month ->
            let
                matches : List a
                matches =
                    rowsInMonth filterWindow months state dateOf rows

                rowCount : Int
                rowCount =
                    List.length matches

                pageCount : Int
                pageCount =
                    max 1 ((rowCount + pageSize - 1) // pageSize)

                page : Int
                page =
                    if Just month == state.month then
                        clamp 1 pageCount state.page

                    else
                        1

                offset : Int
                offset =
                    (page - 1) * pageSize
            in
            ( matches |> List.drop offset |> List.take pageSize
            , Just
                { month = month
                , months = months
                , page = page
                , pageCount = pageCount
                , firstRow = min rowCount (offset + 1)
                , lastRow = min rowCount (offset + pageSize)
                , rowCount = rowCount
                }
            )


selectedMonth : FilterWindow -> List String -> State -> Maybe String
selectedMonth filterWindow months state =
    case filterWindow of
        AllTime ->
            case state.month of
                Just month ->
                    if List.member month months then
                        Just month

                    else
                        List.head months

                Nothing ->
                    List.head months

        _ ->
            Nothing
