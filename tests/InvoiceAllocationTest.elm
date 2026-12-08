module InvoiceAllocationTest exposing (suite)

import Accounting exposing (Currency(..), Movement, MovementType(..))
import Allocation exposing (AllocationIntent, AllocationStrategy(..), AutoSelectionReason(..), TargetSelectionSource(..))
import Expect
import InvoiceAllocation exposing (AllocationKind(..), DocumentStatus(..))
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "InvoiceAllocation"
        [ test "allocates expense payments oldest due first and overpays oldest selected invoice" <|
            \_ ->
                let
                    inv1 : Movement
                    inv1 =
                        movement "inv-1" SupplierInvoiceMovement "supplier" USD 100 1000 "2026-01-01" Nothing

                    inv2 : Movement
                    inv2 =
                        movement "inv-2" SupplierInvoiceMovement "supplier" USD 100 1000 "2026-02-01" Nothing

                    payment : Movement
                    payment =
                        movement "pay-1" ExpenseMovement "supplier" USD 250 1000 "2026-03-01" (intent [ "inv-2", "inv-1" ])

                    allocations : List InvoiceAllocation.Allocation
                    allocations =
                        InvoiceAllocation.allocate [ inv2, payment, inv1 ]
                in
                Expect.all
                    [ \_ -> Expect.equal 3 (List.length allocations)
                    , \_ -> Expect.equal [ "inv-1", "inv-2", "inv-1" ] (List.map .targetMovementId allocations)
                    , \_ -> Expect.equal [ 100, 100, 50 ] (List.map .amountInTargetCurrency allocations)
                    , \_ -> Expect.equal OverSettled (InvoiceAllocation.invoiceSettlementFor allocations inv1).status
                    , \_ -> Expect.within (Expect.Absolute 0.0001) -50 (InvoiceAllocation.invoiceSettlementFor allocations inv1).remainingDue
                    , \_ -> Expect.equal FullySettled (InvoiceAllocation.invoiceSettlementFor allocations inv2).status
                    ]
                    ()
        , test "allocates ARS payment to USD invoice using the payment exchange rate" <|
            \_ ->
                let
                    invoice : Movement
                    invoice =
                        movement "inv-usd" SupplierInvoiceMovement "supplier" USD 100 1485 "2026-01-01" Nothing

                    payment : Movement
                    payment =
                        movement "pay-ars" ExpenseMovement "supplier" ARS 148500 1485 "2026-01-02" (intent [ "inv-usd" ])

                    allocations : List InvoiceAllocation.Allocation
                    allocations =
                        InvoiceAllocation.allocate [ invoice, payment ]
                in
                case allocations of
                    [ allocation ] ->
                        Expect.all
                            [ \actual -> Expect.equal ExpenseToInvoice actual.kind
                            , \actual -> Expect.within (Expect.Absolute 0.0001) 148500 actual.amountInSourceCurrency
                            , \actual -> Expect.within (Expect.Absolute 0.0001) 100 actual.amountInTargetCurrency
                            , \_ -> Expect.equal FullySettled (InvoiceAllocation.invoiceSettlementFor allocations invoice).status
                            ]
                            allocation

                    _ ->
                        Expect.fail "Expected one allocation"
        , test "does not allocate across accounts" <|
            \_ ->
                let
                    invoice : Movement
                    invoice =
                        movement "inv-1" SupplierInvoiceMovement "supplier-a" USD 100 1000 "2026-01-01" Nothing

                    payment : Movement
                    payment =
                        movement "pay-1" ExpenseMovement "supplier-b" USD 100 1000 "2026-01-02" (intent [ "inv-1" ])
                in
                InvoiceAllocation.allocate [ invoice, payment ]
                    |> Expect.equal []
        , test "credit note offsets an already paid invoice and creates overpayment" <|
            \_ ->
                let
                    invoice : Movement
                    invoice =
                        movement "inv-1" SupplierInvoiceMovement "supplier" USD 1000 1000 "2026-01-01" Nothing

                    payment : Movement
                    payment =
                        movement "pay-1" ExpenseMovement "supplier" USD 1000 1000 "2026-01-02" (intent [ "inv-1" ])

                    creditNote : Movement
                    creditNote =
                        movement "cn-1" SupplierCreditNoteMovement "supplier" USD 200 1000 "2026-01-03" (intent [ "inv-1" ])

                    allocations : List InvoiceAllocation.Allocation
                    allocations =
                        InvoiceAllocation.allocate [ invoice, payment, creditNote ]
                in
                Expect.all
                    [ \_ -> Expect.equal OverSettled (InvoiceAllocation.invoiceSettlementFor allocations invoice).status
                    , \_ -> Expect.within (Expect.Absolute 0.0001) -200 (InvoiceAllocation.invoiceSettlementFor allocations invoice).remainingDue
                    , \_ -> Expect.equal FullySettled (InvoiceAllocation.creditNoteSettlementFor allocations creditNote).status
                    ]
                    ()
        , test "refund income allocated to credit note reduces its invoice offset" <|
            \_ ->
                let
                    invoice : Movement
                    invoice =
                        movement "inv-1" SupplierInvoiceMovement "supplier" USD 1000 1000 "2026-01-01" Nothing

                    payment : Movement
                    payment =
                        movement "pay-1" ExpenseMovement "supplier" USD 1000 1000 "2026-01-02" (intent [ "inv-1" ])

                    creditNote : Movement
                    creditNote =
                        movement "cn-1" SupplierCreditNoteMovement "supplier" USD 200 1000 "2026-01-03" (intent [ "inv-1" ])

                    refund : Movement
                    refund =
                        movement "refund-1" IncomeMovement "supplier" USD 200 1000 "2026-01-04" (intent [ "cn-1" ])

                    allocations : List InvoiceAllocation.Allocation
                    allocations =
                        InvoiceAllocation.allocate [ invoice, payment, creditNote, refund ]
                in
                Expect.all
                    [ \_ -> Expect.equal FullySettled (InvoiceAllocation.invoiceSettlementFor allocations invoice).status
                    , \_ -> Expect.within (Expect.Absolute 0.0001) 0 (InvoiceAllocation.invoiceSettlementFor allocations invoice).remainingDue
                    , \_ -> Expect.equal FullySettled (InvoiceAllocation.creditNoteSettlementFor allocations creditNote).status
                    , \_ -> Expect.equal [ IncomeToCreditNote, ExpenseToInvoice ] (List.map .kind allocations)
                    ]
                    ()
        , test "auto target resolution exact-matches a same-account invoice" <|
            \_ ->
                let
                    invoice : Movement
                    invoice =
                        movement "inv-1" SupplierInvoiceMovement "supplier" USD 100 1000 "2026-01-01" Nothing

                    payment : Movement
                    payment =
                        relatedCashflow (movement "pay-1" ExpenseMovement "supplier" USD 100 1000 "2026-01-02" Nothing)
                in
                case InvoiceAllocation.resolveAutoTargets [ invoice ] payment of
                    Just resolvedIntent ->
                        Expect.all
                            [ \actual -> Expect.equal [ "inv-1" ] actual.targetIds
                            , \actual -> Expect.equal (AutoSelectedTargets AutoExactRemainingDueMatch) actual.targetSelectionSource
                            ]
                            resolvedIntent

                    Nothing ->
                        Expect.fail "Expected auto-selected allocation intent"
        , test "auto target resolution selects all open documents when there is no exact match" <|
            \_ ->
                let
                    inv1 : Movement
                    inv1 =
                        movement "inv-1" SupplierInvoiceMovement "supplier" USD 100 1000 "2026-01-01" Nothing

                    inv2 : Movement
                    inv2 =
                        movement "inv-2" SupplierInvoiceMovement "supplier" USD 100 1000 "2026-02-01" Nothing

                    payment : Movement
                    payment =
                        relatedCashflow (movement "pay-1" ExpenseMovement "supplier" USD 150 1000 "2026-03-01" Nothing)
                in
                case InvoiceAllocation.resolveAutoTargets [ inv2, inv1 ] payment of
                    Just resolvedIntent ->
                        Expect.all
                            [ \actual -> Expect.equal [ "inv-1", "inv-2" ] actual.targetIds
                            , \actual -> Expect.equal (AutoSelectedTargets AutoAllOpenDocuments) actual.targetSelectionSource
                            ]
                            resolvedIntent

                    Nothing ->
                        Expect.fail "Expected auto-selected allocation intent"
        , test "auto target resolution records no candidates" <|
            \_ ->
                let
                    payment : Movement
                    payment =
                        relatedCashflow (movement "pay-1" ExpenseMovement "supplier" USD 150 1000 "2026-03-01" Nothing)
                in
                case InvoiceAllocation.resolveAutoTargets [] payment of
                    Just resolvedIntent ->
                        Expect.all
                            [ \actual -> Expect.equal [] actual.targetIds
                            , \actual -> Expect.equal (AutoSelectedTargets AutoNoCandidates) actual.targetSelectionSource
                            ]
                            resolvedIntent

                    Nothing ->
                        Expect.fail "Expected auto-selected allocation intent"
        , test "credit note only offsets same-currency invoices" <|
            \_ ->
                let
                    invoice : Movement
                    invoice =
                        movement "inv-ars" SupplierInvoiceMovement "supplier" ARS 100000 1000 "2026-01-01" Nothing

                    creditNote : Movement
                    creditNote =
                        movement "cn-usd" SupplierCreditNoteMovement "supplier" USD 100 1000 "2026-01-02" (intent [ "inv-ars" ])
                in
                InvoiceAllocation.allocate [ invoice, creditNote ]
                    |> Expect.equal []
        , test "matches provider ID across accounts in exact currency, ordering ties by invoice ID" <|
            \_ ->
                let
                    invoices : List Movement
                    invoices =
                        [ providerMovement "b" SupplierInvoiceMovement "vendor" USD 50 "2026-01-02"
                        , providerMovement "a" SupplierInvoiceMovement "vendor" USD 50 "2026-01-02"
                        , providerMovement "z" SupplierInvoiceMovement "vendor" USD 50 "2026-01-01"
                        , providerMovement "ars" SupplierInvoiceMovement "vendor" ARS 50000 "2025-12-01"
                        , providerMovement "other" SupplierInvoiceMovement "other" USD 50 "2025-12-01"
                        ]

                    payment : Movement
                    payment =
                        relatedCashflow (providerMovement "pay" ExpenseMovement "vendor" USD 110 "2026-02-01")
                in
                InvoiceAllocation.allocate ({ payment | accountId = "bank", provider = Just { id = "vendor", name = "Renamed" } } :: invoices)
                    |> List.map (\allocation -> ( allocation.targetMovementId, allocation.amountInTargetCurrency ))
                    |> Expect.equal [ ( "z", 50 ), ( "a", 50 ), ( "b", 10 ) ]
        , test "keeps provider and legacy targets separate and ignores intents on unrelated provider cashflows" <|
            \_ ->
                let
                    providerInvoice : Movement
                    providerInvoice =
                        providerMovement "provider-invoice" SupplierInvoiceMovement "vendor" USD 100 "2026-01-01"

                    legacyInvoice : Movement
                    legacyInvoice =
                        movement "legacy-invoice" SupplierInvoiceMovement "bank" USD 100 1000 "2026-01-02" Nothing

                    legacyPayment : Movement
                    legacyPayment =
                        movement "legacy-pay" ExpenseMovement "bank" USD 100 1000 "2026-01-03" (intent [ providerInvoice.id, legacyInvoice.id ])

                    providerPayment : Movement
                    providerPayment =
                        relatedCashflow (providerMovement "provider-pay" ExpenseMovement "vendor" USD 40 "2026-01-03")

                    unrelatedPayment : Movement
                    unrelatedPayment =
                        providerMovement "unrelated-pay" ExpenseMovement "vendor" USD 70 "2026-01-03"
                in
                InvoiceAllocation.allocate
                    [ providerInvoice
                    , legacyInvoice
                    , legacyPayment
                    , { unrelatedPayment | allocationIntent = intent [ providerInvoice.id ] }
                    , { providerPayment | allocationIntent = intent [ legacyInvoice.id ] }
                    ]
                    |> List.map (\allocation -> ( allocation.sourceMovementId, allocation.targetMovementId ))
                    |> Expect.equal [ ( legacyPayment.id, legacyInvoice.id ), ( providerPayment.id, providerInvoice.id ) ]
        , test "refunds only matching credit notes up to their remaining amounts in source date and ID order" <|
            \_ ->
                let
                    documents : List Movement
                    documents =
                        [ providerMovement "invoice" SupplierInvoiceMovement "vendor" USD 100 "2026-01-01"
                        , providerMovement "note-b" SupplierCreditNoteMovement "vendor" USD 70 "2026-01-02"
                        , providerMovement "note-a" SupplierCreditNoteMovement "vendor" USD 30 "2026-01-01"
                        , providerMovement "other-note" SupplierCreditNoteMovement "other" USD 100 "2026-01-01"
                        , providerMovement "ars-note" SupplierCreditNoteMovement "vendor" ARS 100000 "2026-01-01"
                        ]

                    refund : String -> Float -> Movement
                    refund id amount =
                        relatedCashflow (providerMovement id IncomeMovement "vendor" USD amount "2026-02-01")
                in
                InvoiceAllocation.allocate (refund "refund-b" 100 :: refund "refund-a" 40 :: documents)
                    |> List.map (\allocation -> ( allocation.kind, ( allocation.sourceMovementId, allocation.targetMovementId, allocation.amountInTargetCurrency ) ))
                    |> Expect.equal
                        [ ( IncomeToCreditNote, ( "refund-a", "note-a", 30 ) )
                        , ( IncomeToCreditNote, ( "refund-a", "note-b", 10 ) )
                        , ( IncomeToCreditNote, ( "refund-b", "note-b", 60 ) )
                        ]
        , test "puts surplus only on the newest invoice and reapplies it to a later invoice with original source IDs" <|
            \_ ->
                let
                    older : Movement
                    older =
                        providerMovement "a" SupplierInvoiceMovement "vendor" USD 100 "2026-01-01"

                    newest : Movement
                    newest =
                        providerMovement "b" SupplierInvoiceMovement "vendor" USD 50 "2026-01-01"

                    next : Movement
                    next =
                        providerMovement "c" SupplierInvoiceMovement "vendor" USD 80 "2026-03-01"

                    note : Movement
                    note =
                        providerMovement "note" SupplierCreditNoteMovement "vendor" USD 200 "2026-01-02"

                    refund : Movement
                    refund =
                        relatedCashflow (providerMovement "refund" IncomeMovement "vendor" USD 20 "2026-02-01")

                    payment : Movement
                    payment =
                        relatedCashflow (providerMovement "payment" ExpenseMovement "vendor" USD 40 "2026-01-03")

                    before : List InvoiceAllocation.Allocation
                    before =
                        InvoiceAllocation.allocate [ newest, payment, refund, note, older ]

                    after : List InvoiceAllocation.Allocation
                    after =
                        InvoiceAllocation.allocate [ newest, payment, refund, note, older, next ]
                in
                Expect.all
                    [ \_ -> Expect.equal 0 (InvoiceAllocation.invoiceSettlementFor before older).remainingDue
                    , \_ -> Expect.equal -70 (InvoiceAllocation.invoiceSettlementFor before newest).remainingDue
                    , \_ -> Expect.equal 0 (InvoiceAllocation.invoiceSettlementFor after newest).remainingDue
                    , \_ -> Expect.equal 10 (InvoiceAllocation.invoiceSettlementFor after next).remainingDue
                    , \_ ->
                        after
                            |> List.filter (\allocation -> allocation.targetMovementId == next.id)
                            |> List.map (\allocation -> ( allocation.kind, allocation.sourceMovementId, allocation.amountInTargetCurrency ))
                            |> Expect.equal [ ( CreditNoteToInvoice, note.id, 30 ), ( ExpenseToInvoice, payment.id, 40 ) ]
                    ]
                    ()
        , test "keeps credit on the note when no matching invoice exists" <|
            \_ ->
                let
                    note : Movement
                    note =
                        providerMovement "note" SupplierCreditNoteMovement "vendor" ARS 100 "2026-01-01"

                    allocations : List InvoiceAllocation.Allocation
                    allocations =
                        InvoiceAllocation.allocate [ note ]
                in
                Expect.equal 100 (InvoiceAllocation.creditNoteSettlementFor allocations note).remainingDue
        , test "provider allocations and statuses distinguish a cent of ARS from zero" <|
            \_ ->
                let
                    invoice : Movement
                    invoice =
                        providerMovement "invoice" SupplierInvoiceMovement "vendor" ARS 0.02 "2026-01-01"

                    payment : Movement
                    payment =
                        relatedCashflow (providerMovement "payment" ExpenseMovement "vendor" ARS 0.01 "2026-01-02")

                    settlement : InvoiceAllocation.DocumentSettlement
                    settlement =
                        InvoiceAllocation.invoiceSettlementFor (InvoiceAllocation.allocate [ invoice, payment ]) invoice
                in
                Expect.all
                    [ \actual -> Expect.equal PartiallySettled actual.status
                    , \actual -> Expect.within (Expect.Absolute 0.0001) 0.01 actual.remainingDue
                    ]
                    settlement
        ]


providerMovement : String -> MovementType -> String -> Currency -> Float -> String -> Movement
providerMovement id movementType providerId currency amount date =
    let
        base : Movement
        base =
            movement id movementType "bank" currency amount 1000 date Nothing
    in
    { base | provider = Just { id = providerId, name = "Supplier" } }


intent : List String -> Maybe AllocationIntent
intent targetIds =
    Just
        { targetIds = targetIds
        , targetSelectionSource = UserSelectedTargets
        , strategy = OldestDueFirstThenOverpayOldest
        }


relatedCashflow : Movement -> Movement
relatedCashflow movement_ =
    { movement_ | relatedToInvoice = True }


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
