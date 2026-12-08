module View.Pagination exposing (Config, controls, pageRow)

import Html exposing (Html, button, div, nav, span, td, text, tr)
import Html.Attributes exposing (attribute, class, classList, colspan, disabled, id, tabindex, title, type_)
import Html.Events exposing (onClick)
import Pagination exposing (Navigation)


type alias Config msg =
    { state : Pagination.State
    , onPage : Int -> Bool -> msg
    }


controls : Config msg -> Maybe Navigation -> Html msg
controls config navigation =
    case navigation of
        Just page ->
            nav [ class "table-pagination table-pagination--top", id "page-navigation", tabindex -1, attribute "aria-label" "Paginación superior" ]
                (pageControls config False page)

        Nothing ->
            text ""


pageRow : Int -> Config msg -> Maybe Navigation -> List (Html msg)
pageRow columns config navigation =
    case navigation of
        Just page ->
            [ tr [ class "table-pagination-row" ]
                [ td [ colspan columns ]
                    [ nav [ class "table-pagination", attribute "aria-label" "Paginación inferior" ]
                        (pageControls config True page)
                    ]
                ]
            ]

        Nothing ->
            []


pageControls : Config msg -> Bool -> Navigation -> List (Html msg)
pageControls config fromBottom navigation =
    [ div [ class "segmented-control table-pagination__steps" ]
        (arrow config fromBottom "‹" "Página anterior" (navigation.page - 1) (navigation.page == 1)
            :: List.map (pageIndex config fromBottom navigation.page) (Pagination.pageNumbers navigation)
            ++ [ arrow config fromBottom "›" "Página siguiente" (navigation.page + 1) (navigation.page == navigation.pageCount) ]
        )
    , span [ class "table-pagination__range", attribute "role" "status" ]
        [ text
            (String.fromInt navigation.firstRow
                ++ "–"
                ++ String.fromInt navigation.lastRow
                ++ " de "
                ++ String.fromInt navigation.rowCount
            )
        ]
    ]


arrow : Config msg -> Bool -> String -> String -> Int -> Bool -> Html msg
arrow config fromBottom icon label page unavailable =
    button
        [ type_ "button"
        , class "segmented-control__option table-pagination__arrow"
        , attribute "aria-label" label
        , title label
        , disabled unavailable
        , onClick (config.onPage page fromBottom)
        ]
        [ span [ attribute "aria-hidden" "true" ] [ text icon ] ]


pageIndex : Config msg -> Bool -> Int -> Int -> Html msg
pageIndex config fromBottom activePage page =
    button
        ([ type_ "button"
         , classList
            [ ( "segmented-control__option", True )
            , ( "segmented-control__option--active", page == activePage )
            ]
         , attribute "aria-label" ("Página " ++ String.fromInt page)
         ]
            ++ (if page == activePage then
                    [ attribute "aria-current" "page" ]

                else
                    [ onClick (config.onPage page fromBottom) ]
               )
        )
        [ text (String.fromInt page) ]
