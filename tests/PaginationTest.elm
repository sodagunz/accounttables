module PaginationTest exposing (suite)

import Accounting exposing (FilterWindow(..))
import Expect
import Model exposing (ViewMode(..))
import Pagination
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "Complete-view pagination"
        [ test "lists months with activity newest first and defaults to the latest" <|
            \_ ->
                let
                    dates : List String
                    dates =
                        [ "2025-12-02", "2026-03-19", "2026-01-03", "2026-03-01" ]

                    months : List String
                    months =
                        Pagination.monthOptions dates

                    ( rows, navigation ) =
                        Pagination.slice AllTime months Pagination.initial identity dates
                in
                Expect.equal
                    ( [ "2026-03", "2026-01", "2025-12" ], [ "2026-03-19", "2026-03-01" ], Just 1 )
                    ( months, rows, Maybe.map .pageCount navigation )
        , test "the month strip shows four active months and skips gaps in either direction" <|
            \_ ->
                let
                    months : List String
                    months =
                        [ "2026-12", "2026-11", "2026-09", "2026-08", "2026-03", "2025-12" ]
                in
                Expect.all
                    [ \_ ->
                        Pagination.monthWindow "2026-12" months
                            |> Expect.equal { months = List.take 4 months, newer = Nothing, older = Just "2026-11" }
                    , \_ ->
                        Pagination.monthWindow "2026-09" months
                            |> Expect.equal { months = List.take 4 (List.drop 1 months), newer = Just "2026-11", older = Just "2026-08" }
                    , \_ ->
                        Pagination.monthWindow "2025-12" months
                            |> Expect.equal { months = List.drop 2 months, newer = Just "2026-03", older = Nothing }
                    ]
                    ()
        , test "splits a busy month into 50-row pages without changing the order" <|
            \_ ->
                let
                    ( rows, navigation ) =
                        Pagination.slice AllTime [ "2026-06" ] { month = Just "2026-06", page = 2 } (always "2026-06-02") (List.range 1 121)
                in
                Expect.equal
                    ( List.range 51 100, Just ( 51, 100, 3 ) )
                    ( rows, Maybe.map (\page -> ( page.firstRow, page.lastRow, page.pageCount )) navigation )
        , test "keeps the selected month even if a filter removes every matching row" <|
            \_ ->
                let
                    ( rows, navigation ) =
                        Pagination.slice AllTime [ "2026-06", "2026-05" ] { month = Just "2026-05", page = 4 } identity [ "2026-06-02" ]
                in
                Expect.equal ( [], Just ( "2026-05", 1, 0 ) ) ( rows, Maybe.map (\page -> ( page.month, page.page, page.rowCount )) navigation )
        , test "does not limit date presets and exports the entire selected month" <|
            \_ ->
                let
                    dates : List String
                    dates =
                        "2026-06-01" :: List.repeat 51 "2026-05-01"

                    months : List String
                    months =
                        Pagination.monthOptions dates

                    state : Pagination.State
                    state =
                        { month = Just "2026-05", page = 2 }
                in
                Expect.equal
                    ( ( dates, Nothing ), List.repeat 51 "2026-05-01" )
                    ( Pagination.slice ThisYear months state identity dates
                    , Pagination.rowsInMonth AllTime months state identity dates
                    )
        , test "the two views keep independent months and reset their pages without resetting months" <|
            \_ ->
                let
                    model : Model.Model
                    model =
                        Model.initial
                            |> Model.updatePagination CashflowView (always { month = Just "2026-06", page = 3 })
                            |> Model.updatePagination InvoiceView (always { month = Just "2026-05", page = 2 })

                    reset : Model.Model
                    reset =
                        Model.resetPages model
                in
                Expect.equal
                    ( { month = Just "2026-06", page = 3 }, { month = Just "2026-05", page = 2 }, [ 1, 1 ] )
                    ( Model.paginationFor CashflowView model
                    , Model.paginationFor InvoiceView model
                    , List.map (\mode -> (Model.paginationFor mode reset).page) [ CashflowView, InvoiceView ]
                    )
        ]
