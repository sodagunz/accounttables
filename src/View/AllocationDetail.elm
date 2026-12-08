module View.AllocationDetail exposing (Config, balanceLabel, hasInvoiceCredit, inspectButton, isExpanded, statusLabel, withRow)

import Accounting exposing (Movement, MovementType(..), descriptionDisplay, isInvoiceMovement, isInvoiceRelatedCashflow)
import Html exposing (Html, button, div, h3, li, p, span, td, text, tr, ul)
import Html.Attributes exposing (attribute, class, classList, colspan, id, tabindex, title, type_)
import Html.Events exposing (onClick)
import InvoiceAllocation exposing (Allocation, DocumentStatus(..))
import InvoiceReport exposing (DocumentRow)
import Provider
import Util.Date exposing (DateDisplay, formatDate)
import Util.Format exposing (formatMoney)


type alias Config msg =
    { movements : List Movement
    , path : List String
    , dateDisplay : DateDisplay
    , onInspect : String -> msg
    , onBack : msg
    , onToggle : String -> msg
    }


hasInvoiceCredit : DocumentRow -> Bool
hasInvoiceCredit row =
    row.movement.movementType == SupplierInvoiceMovement && row.settlement.status == OverSettled


statusLabel : DocumentRow -> String
statusLabel row =
    if hasInvoiceCredit row then
        "Saldo a favor"

    else
        row.statusLabel


balanceLabel : DocumentRow -> String
balanceLabel row =
    let
        amount : String
        amount =
            formatMoney row.settlement.currency (abs row.settlement.remainingDue)
    in
    case row.settlement.status of
        FullySettled ->
            "Sin saldo"

        OverSettled ->
            if hasInvoiceCredit row then
                "A favor · " ++ amount

            else
                "Excedente · " ++ amount

        _ ->
            case row.movement.movementType of
                SupplierInvoiceMovement ->
                    "Por pagar · " ++ amount

                _ ->
                    "Por aplicar o cobrar · " ++ amount


isExpanded : Config msg -> String -> Bool
isExpanded config movementId =
    (config.path |> List.reverse |> List.head) == Just movementId


withRow : Int -> Config msg -> String -> Html msg -> List (Html msg)
withRow columns config movementId parentRow =
    case config.path of
        currentId :: previous ->
            if isExpanded config movementId then
                [ parentRow
                , tr [ class "allocation-detail-row", id (detailId movementId) ]
                    [ td [ colspan columns ]
                        [ div [ class "allocation-detail" ]
                            [ div [ class "allocation-detail__header" ]
                                [ h3 [ id "movement-allocation-detail", tabindex -1 ] [ text "Aplicaciones" ]
                                , if List.isEmpty previous then
                                    text ""

                                  else
                                    detailButton config.onBack "Volver"
                                ]
                            , case findMovement currentId config.movements of
                                Just movement ->
                                    detailBody config (not (List.isEmpty previous)) movement

                                Nothing ->
                                    p [] [ text "Este movimiento ya no está disponible." ]
                            ]
                        ]
                    ]
                ]

            else
                [ parentRow ]

        [] ->
            [ parentRow ]


detailBody : Config msg -> Bool -> Movement -> Html msg
detailBody config showMovement movement =
    let
        report : InvoiceReport.Report
        report =
            InvoiceReport.build config.movements (List.filter isInvoiceMovement config.movements) []

        currentRow : Maybe DocumentRow
        currentRow =
            findRow movement.id report.rows

        related : List Allocation
        related =
            report.allocations
                |> List.filter (\allocation -> allocation.sourceMovementId == movement.id || allocation.targetMovementId == movement.id)
                |> List.foldl mergeAllocation []
                |> List.reverse
    in
    div []
        [ if showMovement then
            p [ class "allocation-detail__subject" ] [ text (movementLabel config.dateDisplay movement ++ " · " ++ formatMoney movement.inputCurrency (abs movement.inputAmount)) ]

          else
            text ""
        , case currentRow of
            Just row ->
                p [ class "allocation-detail__summary" ]
                    [ text ("Aplicado: " ++ formatMoney row.settlement.currency row.settlement.allocatedAmount ++ " · ")
                    , span [ class (creditClass row) ] [ text (balanceLabel row) ]
                    ]

            Nothing ->
                if isInvoiceRelatedCashflow movement then
                    cashflowSummary movement related

                else
                    text ""
        , if List.isEmpty related then
            p [] [ text "No hay aplicaciones registradas para este movimiento." ]

          else
            ul [ class "allocation-detail__list" ] (List.map (allocationLine config report.rows movement.id) related)
        ]


cashflowSummary : Movement -> List Allocation -> Html msg
cashflowSummary movement allocations =
    let
        applied : Float
        applied =
            List.sum (List.map .amountInSourceCurrency allocations)

        unapplied : Float
        unapplied =
            max 0 (abs movement.inputAmount - applied)
    in
    p [ class "allocation-detail__summary" ]
        [ text (Provider.display movement.provider ++ " · Aplicado: " ++ formatMoney movement.inputCurrency applied)
        , if unapplied >= 0.005 then
            text (" · Sin aplicar: " ++ formatMoney movement.inputCurrency unapplied)

          else
            text ""
        ]


mergeAllocation : Allocation -> List Allocation -> List Allocation
mergeAllocation allocation allocations =
    case allocations of
        [] ->
            [ allocation ]

        first :: rest ->
            if first.sourceMovementId == allocation.sourceMovementId && first.targetMovementId == allocation.targetMovementId && first.kind == allocation.kind then
                { first
                    | amountInSourceCurrency = first.amountInSourceCurrency + allocation.amountInSourceCurrency
                    , amountInTargetCurrency = first.amountInTargetCurrency + allocation.amountInTargetCurrency
                }
                    :: rest

            else
                first :: mergeAllocation allocation rest


allocationLine : Config msg -> List DocumentRow -> String -> Allocation -> Html msg
allocationLine config rows currentId allocation =
    let
        outgoing : Bool
        outgoing =
            allocation.sourceMovementId == currentId

        otherId : String
        otherId =
            if outgoing then
                allocation.targetMovementId

            else
                allocation.sourceMovementId

        applied : String
        applied =
            if allocation.sourceCurrency == allocation.targetCurrency then
                formatMoney allocation.targetCurrency allocation.amountInTargetCurrency

            else
                formatMoney allocation.sourceCurrency allocation.amountInSourceCurrency
                    ++ " → "
                    ++ formatMoney allocation.targetCurrency allocation.amountInTargetCurrency
    in
    li []
        [ findMovement otherId config.movements
            |> Maybe.map (\other -> detailButton (config.onInspect other.id) (movementLabel config.dateDisplay other))
            |> Maybe.withDefault (text "Movimiento no disponible")
        , span [ class "allocation-detail__amount" ] [ text ("Aplicado: " ++ applied) ]
        , if outgoing then
            findRow otherId rows
                |> Maybe.map
                    (\row ->
                        span [ classList [ ( "allocation-detail__status", True ), ( "invoice-balance--credit", hasInvoiceCredit row ) ] ]
                            [ text (statusLabel row ++ " · Saldo actual: " ++ balanceLabel row) ]
                    )
                |> Maybe.withDefault (text "")

          else
            text ""
        ]


creditClass : DocumentRow -> String
creditClass row =
    if hasInvoiceCredit row then
        "invoice-balance--credit"

    else
        ""


movementLabel : DateDisplay -> Movement -> String
movementLabel dateDisplay movement =
    let
        kind : String
        kind =
            case movement.movementType of
                ExpenseMovement ->
                    "Pago"

                IncomeMovement ->
                    "Cobro"

                SupplierInvoiceMovement ->
                    "Factura"

                SupplierCreditNoteMovement ->
                    "Nota de crédito"
    in
    String.join " · "
        [ kind ++ (Maybe.map (\number -> " " ++ number) movement.documentNumber |> Maybe.withDefault "")
        , formatDate dateDisplay movement.date
        , if isInvoiceMovement movement || isInvoiceRelatedCashflow movement || movement.allocationIntent /= Nothing then
            Provider.display movement.provider

          else
            descriptionDisplay movement
        ]


findMovement : String -> List Movement -> Maybe Movement
findMovement movementId movements =
    List.filter (\movement -> movement.id == movementId) movements |> List.head


findRow : String -> List DocumentRow -> Maybe DocumentRow
findRow movementId rows =
    List.filter (\row -> row.movement.id == movementId) rows |> List.head


inspectButton : Config msg -> String -> String -> Html msg
inspectButton config movementId showLabel =
    let
        expanded : Bool
        expanded =
            isExpanded config movementId

        label : String
        label =
            if expanded then
                "Ocultar aplicaciones"

            else
                showLabel
    in
    button
        ([ type_ "button"
         , id ("inspect-" ++ movementId)
         , class "inspect-button"
         , title label
         , attribute "aria-label" label
         , attribute "aria-expanded"
            (if expanded then
                "true"

             else
                "false"
            )
         , onClick (config.onToggle movementId)
         ]
            ++ (if expanded then
                    [ attribute "aria-controls" (detailId movementId) ]

                else
                    []
               )
        )
        [ span [ class "inspect-button__eye", attribute "aria-hidden" "true" ] [] ]


detailId : String -> String
detailId movementId =
    "applications-" ++ movementId


detailButton : msg -> String -> Html msg
detailButton message label =
    button [ type_ "button", class "allocation-detail-link", onClick message ] [ text label ]
