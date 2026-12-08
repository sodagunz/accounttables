module View.MonthPagination exposing (Config, monthControl, pageRow, slice)

import Accounting exposing (FilterWindow)
import Html exposing (Html, button, div, span, td, text, tr)
import Html.Attributes exposing (attribute, class, classList, colspan, disabled, id, tabindex, title, type_)
import Html.Events exposing (onClick)
import Pagination exposing (Navigation)
import Util.Date exposing (formatMonth)


type alias Config msg =
    { months : List String
    , state : Pagination.State
    , onMonth : String -> msg
    , onPage : String -> Int -> Bool -> msg
    }


slice : FilterWindow -> Config msg -> (a -> String) -> List a -> ( List a, Maybe Navigation )
slice filterWindow config =
    Pagination.slice filterWindow config.months config.state


monthControl : Config msg -> Maybe Navigation -> Html msg
monthControl config maybeNavigation =
    case maybeNavigation of
        Nothing ->
            text ""

        Just navigation ->
            let
                window : { months : List String, newer : Maybe String, older : Maybe String }
                window =
                    Pagination.monthWindow navigation.month navigation.months
            in
            div [ class "month-pagination", id "month-navigation", tabindex -1 ]
                [ div [ class "segmented-control month-pagination__months", attribute "role" "group", attribute "aria-label" "Meses del libro" ]
                    (monthArrow config "‹" "Mes más reciente" window.newer
                        :: List.map (monthIndex config navigation.month) window.months
                        ++ [ monthArrow config "›" "Mes más antiguo" window.older ]
                    )
                , pageControl config False maybeNavigation
                ]


monthArrow : Config msg -> String -> String -> Maybe String -> Html msg
monthArrow config icon label target =
    button
        ([ type_ "button"
         , class "segmented-control__option month-pagination__arrow"
         , attribute "aria-label" label
         , title label
         , disabled (target == Nothing)
         ]
            ++ (target |> Maybe.map (\month -> [ onClick (config.onMonth month) ]) |> Maybe.withDefault [])
        )
        [ span [ attribute "aria-hidden" "true" ] [ text icon ] ]


monthIndex : Config msg -> String -> String -> Html msg
monthIndex config activeMonth month =
    let
        date : { name : String, short : String, year : String }
        date =
            formatMonth month

        label : String
        label =
            if date.year == "" then
                date.name

            else
                date.name ++ " de " ++ date.year
    in
    button
        ([ type_ "button"
         , classList
            [ ( "segmented-control__option month-pagination__index", True )
            , ( "segmented-control__option--active", month == activeMonth )
            ]
         , attribute "aria-label" label
         , title label
         ]
            ++ (if month == activeMonth then
                    [ attribute "aria-current" "date" ]

                else
                    [ onClick (config.onMonth month) ]
               )
        )
        [ span [ class "month-pagination__name", attribute "aria-hidden" "true" ] [ text date.name ]
        , span [ class "month-pagination__short", attribute "aria-hidden" "true" ] [ text date.short ]
        , span [ class "month-pagination__year", attribute "aria-hidden" "true" ] [ text date.year ]
        ]


pageRow : Int -> Config msg -> Maybe Navigation -> List (Html msg)
pageRow columns config navigation =
    case navigation of
        Just page ->
            if page.pageCount > 1 then
                [ tr [ class "month-pagination-row" ]
                    [ td [ colspan columns ] [ pageControl config True navigation ] ]
                ]

            else
                []

        Nothing ->
            []


pageControl : Config msg -> Bool -> Maybe Navigation -> Html msg
pageControl config atBottom maybeNavigation =
    case maybeNavigation of
        Nothing ->
            text ""

        Just navigation ->
            if navigation.pageCount <= 1 then
                text ""

            else
                div [ class "month-pagination__pages", attribute "role" "group", attribute "aria-label" "Páginas del mes" ]
                    [ button
                        [ type_ "button", class "cancel-button", disabled (navigation.page <= 1), onClick (config.onPage navigation.month (navigation.page - 1) atBottom) ]
                        [ text "Anterior" ]
                    , span [ attribute "role" "status" ]
                        [ text
                            (String.fromInt navigation.firstRow
                                ++ "–"
                                ++ String.fromInt navigation.lastRow
                                ++ " de "
                                ++ String.fromInt navigation.rowCount
                            )
                        ]
                    , button
                        [ type_ "button", class "cancel-button", disabled (navigation.page >= navigation.pageCount), onClick (config.onPage navigation.month (navigation.page + 1) atBottom) ]
                        [ text "Siguiente" ]
                    ]
