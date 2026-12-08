module MovementFormTest exposing (suite)

import Accounting exposing (Account, Currency(..), Form, Movement, MovementType(..))
import Allocation exposing (AllocationIntent)
import Expect
import Provider
import Test exposing (Test, describe, test)
import View.MovementForm


suite : Test
suite =
    describe "MovementForm"
        [ test "warns when a related payment has no invoice in its provider and currency" <|
            \_ ->
                let
                    invoice : Movement
                    invoice =
                        usdInvoice "inv-1" 100
                in
                View.MovementForm.providerWarning [ { invoice | inputCurrency = ARS } ] relatedExpenseForm invoice.provider
                    |> Expect.equal (Just "No hay facturas de este proveedor en la misma divisa. El importe quedará sin aplicar por ahora.")
        , test "does not warn when the provider invoice belongs to another account" <|
            \_ ->
                let
                    invoice : Movement
                    invoice =
                        usdInvoice "inv-1" 100
                in
                View.MovementForm.providerWarning [ { invoice | accountId = "other" } ] relatedExpenseForm invoice.provider
                    |> Expect.equal Nothing
        , test "hides exchange-rate display for invoice-like forms only" <|
            \_ ->
                Expect.all
                    [ \_ -> Expect.equal True (View.MovementForm.showsExchangeRate relatedExpenseForm)
                    , \_ -> Expect.equal False (View.MovementForm.showsExchangeRate { creditNoteForm | movementType = SupplierInvoiceMovement })
                    , \_ -> Expect.equal False (View.MovementForm.showsExchangeRate creditNoteForm)
                    ]
                    ()
        ]


sampleAccount : Account
sampleAccount =
    { id = "supplier", name = "Proveedor", deletedAt = Nothing }


relatedExpenseForm : Form
relatedExpenseForm =
    { baseForm
        | amount = "100"
        , accountId = sampleAccount.id
        , currency = USD
        , date = "2026-06-20"
        , movementType = ExpenseMovement
        , relatedToInvoice = True
    }


creditNoteForm : Form
creditNoteForm =
    { baseForm
        | amount = "100"
        , accountId = sampleAccount.id
        , currency = USD
        , date = "2026-06-20"
        , movementType = SupplierCreditNoteMovement
        , documentNumber = "NC-001"
        , provider = Provider.Unselected
    }


baseForm : Form
baseForm =
    Accounting.emptyForm


usdInvoice : String -> Float -> Movement
usdInvoice id amount =
    movement id SupplierInvoiceMovement USD amount Nothing


movement : String -> MovementType -> Currency -> Float -> Maybe AllocationIntent -> Movement
movement id movementType currency amount allocationIntent =
    let
        converted : { ars : Float, usd : Float }
        converted =
            Accounting.cashflowFor movementType 1000 currency amount
    in
    { id = id
    , movementType = movementType
    , description = Nothing
    , accountId = sampleAccount.id
    , accountName = sampleAccount.name
    , inputAmount = amount
    , inputCurrency = currency
    , exchangeRate = 1000
    , ars = converted.ars
    , usd = converted.usd
    , date = "2026-06-16"
    , deletedAt = Nothing
    , relatedToInvoice =
        case movementType of
            ExpenseMovement ->
                allocationIntent /= Nothing

            IncomeMovement ->
                allocationIntent /= Nothing

            _ ->
                False
    , documentNumber = Just id
    , provider = Just { id = "factory", name = "Fábrica" }
    , allocationIntent = allocationIntent
    }
