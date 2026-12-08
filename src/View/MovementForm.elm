module View.MovementForm exposing (Config, providerWarning, showsExchangeRate, view)

import Accounting exposing (Account, Currency, Form, Movement, MovementType(..), currencyToString, movementTypeToString)
import Api.Dolar exposing (ExchangeRateStatus(..))
import Html exposing (Html, button, div, input, label, option, p, section, select, span, text)
import Html.Attributes exposing (attribute, autofocus, checked, class, classList, name, step, type_, value)
import Html.Events exposing (onClick, onInput, onSubmit)
import Provider exposing (Provider, Selection(..))
import Time
import Util.Format exposing (formatNumber)


type alias Config msg =
    { form : Form
    , accounts : List Account
    , movements : List Movement
    , exchangeRate : Float
    , exchangeRateStatus : ExchangeRateStatus
    , zone : Time.Zone
    , error : String
    , onDescription : String -> msg
    , onAmount : String -> msg
    , onAccount : String -> msg
    , onCreateAccount : msg
    , onCurrency : String -> msg
    , onDate : String -> msg
    , onMovementType : MovementType -> msg
    , onRelatedToInvoice : Bool -> msg
    , onDocumentNumber : String -> msg
    , providers : List Provider
    , inheritedProvider : Maybe Provider
    , onProvider : Selection -> msg
    , onSubmit : msg
    , onCancel : msg
    }


isInvoiceType : MovementType -> Bool
isInvoiceType movementType =
    movementType == SupplierInvoiceMovement || movementType == SupplierCreditNoteMovement


isCashflowType : MovementType -> Bool
isCashflowType movementType =
    movementType == ExpenseMovement || movementType == IncomeMovement


isRelatedCashflow : Form -> Bool
isRelatedCashflow form =
    isCashflowType form.movementType && form.relatedToInvoice


dateLabel : Form -> String
dateLabel form =
    if isInvoiceType form.movementType then
        "Vencimiento"

    else
        "Fecha"


submitButtonLabel : Form -> String
submitButtonLabel form =
    case form.movementType of
        ExpenseMovement ->
            "Registrar gasto"

        IncomeMovement ->
            "Registrar ingreso"

        SupplierInvoiceMovement ->
            "Registrar factura"

        SupplierCreditNoteMovement ->
            "Registrar nota de crédito"


relatedToInvoiceLabel : MovementType -> String
relatedToInvoiceLabel movementType =
    case movementType of
        IncomeMovement ->
            "Reembolso por nota de crédito"

        _ ->
            "Relacionado a factura"


showsExchangeRate : Form -> Bool
showsExchangeRate form =
    not (isInvoiceType form.movementType)


providerWarning : List Movement -> Form -> Maybe Provider -> Maybe String
providerWarning movements form provider =
    case provider of
        Just selected ->
            let
                targetType : MovementType
                targetType =
                    if form.movementType == IncomeMovement then
                        SupplierCreditNoteMovement

                    else
                        SupplierInvoiceMovement
            in
            if (isRelatedCashflow form || form.movementType == SupplierCreditNoteMovement) && not (List.any (matchesProviderDocument selected targetType form.currency) movements) then
                Just
                    (if targetType == SupplierCreditNoteMovement then
                        "No hay notas de crédito de este proveedor en la misma divisa. El cobro quedará sin aplicar por ahora."

                     else
                        "No hay facturas de este proveedor en la misma divisa. El importe quedará sin aplicar por ahora."
                    )

            else
                Nothing

        Nothing ->
            Nothing


matchesProviderDocument : Provider -> MovementType -> Currency -> Movement -> Bool
matchesProviderDocument provider targetType currency movement =
    movement.deletedAt
        == Nothing
        && movement.movementType
        == targetType
        && movement.inputCurrency
        == currency
        && Maybe.map .id movement.provider
        == Just provider.id


providerSelection : Config msg -> Selection
providerSelection config =
    case ( config.form.provider, config.inheritedProvider ) of
        ( Unselected, Just provider ) ->
            Existing provider

        ( current, _ ) ->
            Provider.withDefault config.providers current


view : Config msg -> Html msg
view config =
    let
        selectedAccountId : String
        selectedAccountId =
            selectedOrDefaultAccountId config.form.accountId config.accounts

        editing : Bool
        editing =
            config.form.editingId /= Nothing

        warningText : Maybe String
        warningText =
            providerWarning config.movements config.form (Provider.resolve "preview-provider" config.providers (providerSelection config))
    in
    section [ class "panel movement-panel" ]
        [ Html.h2 [ class "section-title movement-title" ] [ text "Registrar movimiento" ]
        , Html.form [ class "form-grid", onSubmit config.onSubmit ]
            [ label []
                [ text "Importe"
                , input
                    [ class "amount-input"
                    , type_ "number"
                    , attribute "inputmode" "decimal"
                    , attribute "autocomplete" "off"
                    , attribute "aria-label" "Importe del movimiento"
                    , attribute "min" "0.01"
                    , step "0.01"
                    , autofocus True
                    , value config.form.amount
                    , onInput config.onAmount
                    ]
                    []
                ]
            , div [ class "movement-type" ]
                [ span [ class "movement-type__label" ] [ text "Tipo" ]
                , label
                    [ class "movement-type__option"
                    , classList [ ( "movement-type__option--active", config.form.movementType == ExpenseMovement ) ]
                    ]
                    [ input
                        [ type_ "radio"
                        , name "movement-type"
                        , value (movementTypeToString ExpenseMovement)
                        , checked (config.form.movementType == ExpenseMovement)
                        , onClick (config.onMovementType ExpenseMovement)
                        ]
                        []
                    , span [] [ text "Gasto" ]
                    ]
                , label
                    [ class "movement-type__option"
                    , classList [ ( "movement-type__option--active", config.form.movementType == IncomeMovement ) ]
                    ]
                    [ input
                        [ type_ "radio"
                        , name "movement-type"
                        , value (movementTypeToString IncomeMovement)
                        , checked (config.form.movementType == IncomeMovement)
                        , onClick (config.onMovementType IncomeMovement)
                        ]
                        []
                    , span [] [ text "Ingreso" ]
                    ]
                , label
                    [ class "movement-type__option"
                    , classList [ ( "movement-type__option--active", config.form.movementType == SupplierInvoiceMovement ) ]
                    ]
                    [ input
                        [ type_ "radio"
                        , name "movement-type"
                        , value (movementTypeToString SupplierInvoiceMovement)
                        , checked (config.form.movementType == SupplierInvoiceMovement)
                        , onClick (config.onMovementType SupplierInvoiceMovement)
                        ]
                        []
                    , span [] [ text "Factura" ]
                    ]
                , label
                    [ class "movement-type__option"
                    , classList [ ( "movement-type__option--active", config.form.movementType == SupplierCreditNoteMovement ) ]
                    ]
                    [ input
                        [ type_ "radio"
                        , name "movement-type"
                        , value (movementTypeToString SupplierCreditNoteMovement)
                        , checked (config.form.movementType == SupplierCreditNoteMovement)
                        , onClick (config.onMovementType SupplierCreditNoteMovement)
                        ]
                        []
                    , span [] [ text "N. cred." ]
                    ]
                ]
            , if isInvoiceType config.form.movementType then
                label [ class "document-number-field" ]
                    [ text "Número"
                    , input
                        [ class "document-number-field__input"
                        , type_ "text"
                        , value config.form.documentNumber
                        , onInput config.onDocumentNumber
                        ]
                        []
                    ]

              else
                text ""
            , if isInvoiceType config.form.movementType || isRelatedCashflow config.form then
                providerControl config

              else
                label [ class "description-field" ]
                    [ text "Descripción"
                    , input [ class "description-field__input", type_ "text", value config.form.description, onInput config.onDescription ] []
                    ]
            , label []
                [ text "Cuenta"
                , accountControl config selectedAccountId
                ]
            , div [ class "two-col" ]
                [ label []
                    [ text (dateLabel config.form)
                    , input [ type_ "date", value config.form.date, onInput config.onDate ] []
                    ]
                , label []
                    [ text "Divisa"
                    , select [ value (currencyToString config.form.currency), onInput config.onCurrency ]
                        [ option [ value "ARS" ] [ text "ARS" ]
                        , option [ value "USD" ] [ text "U$D" ]
                        ]
                    ]
                ]
            , if isCashflowType config.form.movementType then
                label [ class "related-to-invoice-field" ]
                    [ input
                        [ type_ "checkbox"
                        , checked config.form.relatedToInvoice
                        , onClick (config.onRelatedToInvoice (not config.form.relatedToInvoice))
                        ]
                        []
                    , span [] [ text (relatedToInvoiceLabel config.form.movementType) ]
                    ]

              else
                text ""
            , if isRelatedCashflow config.form || config.form.movementType == SupplierCreditNoteMovement then
                p [ class "invoice-credit-filter__note" ]
                    [ text "Se aplica automáticamente al mismo proveedor y en la misma divisa, empezando por el vencimiento más antiguo." ]

              else
                text ""
            , if showsExchangeRate config.form then
                exchangeRateView config

              else
                text ""
            , case warningText of
                Just warning ->
                    p [ class "movement-warning" ] [ text warning ]

                Nothing ->
                    text ""
            , if config.error == "" then
                text ""

              else
                p [ class "error" ] [ text config.error ]
            , let
                buttonText : String
                buttonText =
                    if editing then
                        "Guardar cambios"

                    else
                        submitButtonLabel config.form
              in
              button [ class "primary primary--movement", type_ "submit" ] [ text buttonText ]
            , if editing then
                button [ class "cancel-button", type_ "button", onClick config.onCancel ] [ text "Cancelar" ]

              else
                text ""
            ]
        ]


providerControl : Config msg -> Html msg
providerControl config =
    let
        selection : Selection
        selection =
            providerSelection config

        addingProvider : Maybe String
        addingProvider =
            case selection of
                New name ->
                    Just name

                _ ->
                    Nothing
    in
    div [ class "provider-field form-grid" ]
        [ label []
            [ text "Proveedor"
            , select [ onInput (Provider.choose config.providers >> config.onProvider) ]
                (option [ value "unselected", Html.Attributes.selected (selection == Unselected), Html.Attributes.disabled True ] [ text "Seleccionar proveedor" ]
                    :: List.map
                        (\provider ->
                            option [ value provider.id, Html.Attributes.selected (selection == Existing provider) ] [ text provider.name ]
                        )
                        config.providers
                    ++ [ option [ value "new", Html.Attributes.selected (addingProvider /= Nothing) ] [ text "Nuevo proveedor…" ] ]
                )
            ]
        , case addingProvider of
            Just name ->
                div []
                    [ label []
                        [ text "Nombre del proveedor"
                        , input [ type_ "text", value name, onInput (New >> config.onProvider) ] []
                        ]
                    , if List.isEmpty config.providers then
                        p [ class "movement-warning" ]
                            [ text "Al guardar el primer proveedor, las facturas y notas de crédito anteriores sin proveedor mostrarán este nombre. No se modificarán sus registros." ]

                      else
                        text ""
                    ]

            Nothing ->
                text ""
        ]


selectedOrDefaultAccountId : String -> List Account -> String
selectedOrDefaultAccountId selectedAccountId accounts =
    if List.any (\account -> account.id == selectedAccountId) accounts then
        selectedAccountId

    else
        accounts
            |> List.head
            |> Maybe.map .id
            |> Maybe.withDefault ""


createAccountValue : String
createAccountValue =
    "__create_account__"


accountControl : Config msg -> String -> Html msg
accountControl config selectedAccountId =
    case config.accounts of
        [] ->
            button
                [ class "select-action"
                , type_ "button"
                , onClick config.onCreateAccount
                ]
                [ text "Agregar una cuenta" ]

        _ ->
            select
                [ value selectedAccountId
                , onInput
                    (\value ->
                        if value == createAccountValue then
                            config.onCreateAccount

                        else
                            config.onAccount value
                    )
                ]
                (List.map accountOption config.accounts
                    ++ [ option [ value createAccountValue ] [ text "Agregar una cuenta" ] ]
                )


accountOption : Account -> Html msg
accountOption account =
    option [ value account.id ] [ text account.name ]


exchangeRateView : Config msg -> Html msg
exchangeRateView config =
    let
        status : Maybe String
        status =
            case config.exchangeRateStatus of
                LoadingRate ->
                    Just "Buscando cotización bolsa para la fecha elegida..."

                LoadedRate ->
                    Nothing

                FailedRate message ->
                    Just message
    in
    div [ class "rate-status" ]
        (p [ class "rate-status__value" ]
            [ text ("Cot. Aprox: " ++ formatNumber config.exchangeRate ++ " ARS/USD") ]
            :: (case status of
                    Just message ->
                        [ p [ class "rate-status__meta" ] [ text message ] ]

                    Nothing ->
                        []
               )
        )
