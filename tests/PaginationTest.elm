module PaginationTest exposing (suite)

import Expect
import Model exposing (ViewMode(..))
import Pagination
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "Table pagination"
        [ test "shows every row without paging controls for views with at most 20 entries" <|
            \_ ->
                [ [], List.range 1 19, List.range 1 20 ]
                    |> List.map (Pagination.slice Pagination.initial)
                    |> Expect.equal [ ( [], Nothing ), ( List.range 1 19, Nothing ), ( List.range 1 20, Nothing ) ]
        , test "starts paging at 21 entries, with one entry on the second page" <|
            \_ ->
                let
                    entries : List Int
                    entries =
                        List.range 1 21
                in
                Expect.equal
                    ( ( List.range 1 20, Just { page = 1, pageCount = 2, firstRow = 1, lastRow = 20, rowCount = 21 } )
                    , ( [ 21 ], Just { page = 2, pageCount = 2, firstRow = 21, lastRow = 21, rowCount = 21 } )
                    )
                    ( Pagination.slice Pagination.initial entries, Pagination.slice 2 entries )
        , test "preserves row order and clamps the page when results shrink" <|
            \_ ->
                Pagination.slice 3 (List.reverse (List.range 1 24))
                    |> Expect.equal ( [ 4, 3, 2, 1 ], Just { page = 2, pageCount = 2, firstRow = 21, lastRow = 24, rowCount = 24 } )
        , test "keeps the active page visible in a bounded window of page numbers" <|
            \_ ->
                [ 1, 7, 11 ]
                    |> List.map (\page -> Pagination.slice page (List.range 1 220) |> Tuple.second |> Maybe.map Pagination.pageNumbers)
                    |> Expect.equal [ Just (List.range 1 5), Just (List.range 5 9), Just (List.range 7 11) ]
        , test "keeps view pages independent and resets both when shared filters change" <|
            \_ ->
                let
                    model : Model.Model
                    model =
                        Model.initial
                            |> Model.updatePagination CashflowView (always 3)
                            |> Model.updatePagination InvoiceView (always 2)

                    reset : Model.Model
                    reset =
                        Model.resetPages model
                in
                Expect.equal
                    ( 3, 2, [ 1, 1 ] )
                    ( Model.paginationFor CashflowView model
                    , Model.paginationFor InvoiceView model
                    , List.map (\mode -> Model.paginationFor mode reset) [ CashflowView, InvoiceView ]
                    )
        ]
