module Pagination exposing (Navigation, State, initial, pageNumbers, slice)


type alias State =
    Int


type alias Navigation =
    { page : Int
    , pageCount : Int
    , firstRow : Int
    , lastRow : Int
    , rowCount : Int
    }


initial : State
initial =
    1


pageSize : Int
pageSize =
    20


slice : State -> List a -> ( List a, Maybe Navigation )
slice requestedPage rows =
    let
        rowCount : Int
        rowCount =
            List.length rows
    in
    if rowCount <= pageSize then
        ( rows, Nothing )

    else
        let
            pageCount : Int
            pageCount =
                (rowCount + pageSize - 1) // pageSize

            page : Int
            page =
                clamp 1 pageCount requestedPage

            offset : Int
            offset =
                (page - 1) * pageSize
        in
        ( rows |> List.drop offset |> List.take pageSize
        , Just
            { page = page
            , pageCount = pageCount
            , firstRow = offset + 1
            , lastRow = min rowCount (offset + pageSize)
            , rowCount = rowCount
            }
        )


pageNumbers : Navigation -> List Int
pageNumbers navigation =
    let
        limit : Int
        limit =
            5

        start : Int
        start =
            clamp 1 (max 1 (navigation.pageCount - limit + 1)) (navigation.page - limit // 2)
    in
    List.range start (min navigation.pageCount (start + limit - 1))
