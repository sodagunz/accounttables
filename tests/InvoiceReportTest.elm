module InvoiceReportTest exposing (suite)

import Accounting exposing (Currency(..), Movement, MovementType(..))
import Allocation exposing (AllocationIntent, AllocationStrategy(..), TargetSelectionSource(..))
import Expect
import Html exposing (table, tbody, td, text, tr)
import Html.Attributes
import InvoiceReport
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector
import Util.Date exposing (DateDisplay(..))
import View.AllocationDetail as AllocationDetail


suite : Test
suite =
    describe "InvoiceReport"
        [ test "uses ledger-wide allocations for period invoice status and remaining due" <|
            \_ ->
                let
                    invoice : Movement
                    invoice =
                        movement "inv-may" SupplierInvoiceMovement "supplier" USD 100 1000 "2026-05-15" Nothing

                    payment : Movement
                    payment =
                        movement "pay-june" ExpenseMovement "supplier" USD 100 1000 "2026-06-01" (intent [ "inv-may" ])

                    report : InvoiceReport.Report
                    report =
                        InvoiceReport.build [ invoice, payment ] [ invoice ] []
                in
                case report.rows of
                    [ row ] ->
                        Expect.all
                            [ \actual -> Expect.equal "Pagada" actual.statusLabel
                            , \actual -> Expect.within (Expect.Absolute 0.0001) 0 actual.settlement.remainingDue
                            , \_ -> Expect.equal "Aplicaciones y cobros" report.summary.settlementContributionLabel
                            , \_ -> Expect.within (Expect.Absolute 0.0001) 0 report.summary.payable.usd
                            ]
                            row

                    _ ->
                        Expect.fail "Expected one invoice report row"
        , test "shows overpayment as credit without changing the signed report balance" <|
            \_ ->
                let
                    invoice : Movement
                    invoice =
                        movement "inv" SupplierInvoiceMovement "supplier" USD 100 1000 "2026-05-15" Nothing

                    payment : Movement
                    payment =
                        movement "pay" ExpenseMovement "supplier" USD 125 1000 "2026-06-01" (intent [ "inv" ])

                    report : InvoiceReport.Report
                    report =
                        InvoiceReport.build [ invoice, payment ] [ invoice ] []
                in
                case report.rows of
                    [ row ] ->
                        Expect.all
                            [ \_ -> Expect.equal True (AllocationDetail.hasInvoiceCredit row)
                            , \_ -> Expect.equal "Saldo a favor" (AllocationDetail.statusLabel row)
                            , \_ -> Expect.equal "A favor · U$D 25,00" (AllocationDetail.balanceLabel row)
                            , \_ -> Expect.within (Expect.Absolute 0.0001) -25 row.settlement.remainingDue
                            ]
                            ()

                    _ ->
                        Expect.fail "Expected one invoice report row"
        , test "shows the applied amount and lets the payment open the related invoice" <|
            \_ ->
                let
                    invoice : Movement
                    invoice =
                        movement "inv" SupplierInvoiceMovement "supplier" USD 100 1000 "2026-05-15" Nothing

                    payment : Movement
                    payment =
                        movement "pay" ExpenseMovement "supplier" USD 125 1000 "2026-06-01" (intent [ "inv" ])

                    detail : Query.Single String
                    detail =
                        table []
                            [ tbody []
                                (AllocationDetail.withRow 5 (detailConfig [ invoice, payment ] [ "pay" ]) "pay" (tr [] [ td [] [ text "Pago" ] ]))
                            ]
                            |> Query.fromHtml
                in
                detail
                    |> Query.find [ Selector.tag "li" ]
                    |> Expect.all
                        [ Query.has [ Selector.text "Aplicado: U$D 125,00" ]
                        , Query.has [ Selector.text "Saldo actual: A favor · U$D 25,00" ]
                        , \line ->
                            line
                                |> Query.find [ Selector.tag "button" ]
                                |> Event.simulate Event.click
                                |> Event.expect "inv"
                        ]
        , test "opens details from an icon with an accessible label and hover text" <|
            \_ ->
                AllocationDetail.inspectButton (detailConfig [] []) "inv" "Ver detalle"
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has
                            [ Selector.attribute (Html.Attributes.attribute "aria-label" "Ver detalle")
                            , Selector.attribute (Html.Attributes.title "Ver detalle")
                            , Selector.attribute (Html.Attributes.attribute "aria-expanded" "false")
                            , Selector.class "inspect-button__eye"
                            ]
                        , \trigger -> trigger |> Event.simulate Event.click |> Event.expect "toggle-inv"
                        ]
        , test "keeps linked details under the original row, with the correct column span" <|
            \_ ->
                let
                    config : AllocationDetail.Config String
                    config =
                        detailConfig [] [ "pay", "inv" ]

                    parent : String -> Html.Html String
                    parent label =
                        tr [] [ td [] [ text label ] ]
                in
                table []
                    [ tbody []
                        (AllocationDetail.withRow 10 config "inv" (parent "Factura")
                            ++ AllocationDetail.withRow 10 config "pay" (parent "Pago")
                        )
                    ]
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.tag "tr" ]
                    |> Expect.all
                        [ Query.count (Expect.equal 3)
                        , \rows ->
                            rows
                                |> Query.index 1
                                |> Query.has
                                    [ Selector.id "applications-inv"
                                    , Selector.attribute (Html.Attributes.colspan 10)
                                    ]
                        ]
        , test "keeps legacy aggregate related cashflow summary when there are no allocation intents" <|
            \_ ->
                let
                    invoice : Movement
                    invoice =
                        movement "inv" SupplierInvoiceMovement "supplier" USD 100 1000 "2026-05-15" Nothing

                    payment : Movement
                    payment =
                        { basePayment | relatedToInvoice = True }

                    basePayment : Movement
                    basePayment =
                        movement "pay" ExpenseMovement "supplier" USD 40 1000 "2026-05-20" Nothing

                    report : InvoiceReport.Report
                    report =
                        InvoiceReport.build [ invoice, payment ] [ invoice ] [ payment ]
                in
                Expect.all
                    [ \_ -> Expect.equal "Movimientos relacionados" report.summary.settlementContributionLabel
                    , \_ -> Expect.within (Expect.Absolute 0.0001) -60 report.summary.payable.usd
                    ]
                    ()
        , test "reports capped provider refunds without allocation intents" <|
            \_ ->
                let
                    note : Movement
                    note =
                        withProvider (movement "note" SupplierCreditNoteMovement "supplier" USD 100 1000 "2026-05-15" Nothing)

                    refund : Movement
                    refund =
                        { baseRefund | relatedToInvoice = True }

                    baseRefund : Movement
                    baseRefund =
                        withProvider (movement "refund" IncomeMovement "bank" USD 125 1000 "2026-05-20" Nothing)

                    report : InvoiceReport.Report
                    report =
                        InvoiceReport.build [ note, refund ] [ note ] [ refund ]
                in
                Expect.all
                    [ \_ -> Expect.equal True report.summary.usesAllocation
                    , \_ -> Expect.equal [ "Reembolsada" ] (List.map .statusLabel report.rows)
                    , \_ -> Expect.within (Expect.Absolute 0.0001) 0 report.summary.payable.usd
                    ]
                    ()
        , test "uses allocation summary for provider documents or related cashflows without a matching counterpart" <|
            \_ ->
                let
                    invoice : Movement
                    invoice =
                        movement "invoice" SupplierInvoiceMovement "supplier" USD 100 1000 "2026-05-15" Nothing

                    payment : Movement
                    payment =
                        withProvider (movement "payment" ExpenseMovement "bank" USD 125 1000 "2026-05-20" Nothing)

                    relatedPayment : Movement
                    relatedPayment =
                        { payment | relatedToInvoice = True }

                    summaries : List InvoiceReport.Summary
                    summaries =
                        [ (InvoiceReport.build [ withProvider invoice ] [ withProvider invoice ] []).summary
                        , (InvoiceReport.build [ invoice, relatedPayment ] [ invoice ] [ relatedPayment ]).summary
                        , (InvoiceReport.build [ invoice, payment ] [ invoice ] []).summary
                        ]
                in
                Expect.all
                    [ \actual -> Expect.equal [ True, True, False ] (List.map .usesAllocation actual)
                    , \actual -> Expect.equal [ -100, -100, -100 ] (List.map (\summary -> summary.payable.usd) actual)
                    ]
                    summaries
        , test "labels credit notes as refunded when refund income allocations exist" <|
            \_ ->
                let
                    invoice : Movement
                    invoice =
                        movement "inv" SupplierInvoiceMovement "supplier" USD 100 1000 "2026-05-15" Nothing

                    creditNote : Movement
                    creditNote =
                        movement "cn" SupplierCreditNoteMovement "supplier" USD 100 1000 "2026-05-16" (intent [ "inv" ])

                    refund : Movement
                    refund =
                        movement "refund" IncomeMovement "supplier" USD 100 1000 "2026-05-17" (intent [ "cn" ])

                    report : InvoiceReport.Report
                    report =
                        InvoiceReport.build [ invoice, creditNote, refund ] [ creditNote ] []
                in
                case report.rows of
                    [ row ] ->
                        Expect.equal "Reembolsada" row.statusLabel

                    _ ->
                        Expect.fail "Expected one credit note report row"
        ]


withProvider : Movement -> Movement
withProvider base =
    { base | provider = Just { id = "provider", name = "Supplier" } }


detailConfig : List Movement -> List String -> AllocationDetail.Config String
detailConfig movements path =
    { movements = movements
    , path = path
    , dateDisplay = NumericDate
    , onInspect = identity
    , onBack = "back"
    , onToggle = \movementId -> "toggle-" ++ movementId
    }


intent : List String -> Maybe AllocationIntent
intent targetIds =
    Just
        { targetIds = targetIds
        , targetSelectionSource = UserSelectedTargets
        , strategy = OldestDueFirstThenOverpayOldest
        }


movement : String -> MovementType -> String -> Currency -> Float -> Float -> String -> Maybe AllocationIntent -> Movement
movement id movementType accountId currency amount exchangeRate date allocationIntent =
    let
        converted : { ars : Float, usd : Float }
        converted =
            Accounting.cashflowFor movementType exchangeRate currency amount
    in
    { id = id
    , movementType = movementType
    , description = Nothing
    , accountId = accountId
    , accountName = accountId
    , inputAmount = amount
    , inputCurrency = currency
    , exchangeRate = exchangeRate
    , ars = converted.ars
    , usd = converted.usd
    , date = date
    , deletedAt = Nothing
    , relatedToInvoice =
        case movementType of
            ExpenseMovement ->
                allocationIntent /= Nothing

            IncomeMovement ->
                allocationIntent /= Nothing

            _ ->
                False
    , documentNumber = Nothing
    , provider = Nothing
    , allocationIntent = allocationIntent
    }
