module UpdateTest exposing (suite)

import Accounting
import Allocation
import Auth exposing (AuthState(..))
import Events
import Expect
import InvoiceAllocation
import Json.Decode as Decode
import Json.Encode as Encode
import Ledger exposing (LoadState(..))
import LedgerTotals
import Model exposing (StorageMode(..))
import Projector
import Provider
import Test exposing (Test, describe, test)
import Update.Accounts as Accounts
import Update.Ledgers as Ledgers
import Update.Movements as Movements


suite : Test
suite =
    describe "Update helpers"
        [ describe "accounts"
            [ test "adds a local account with trimmed name" <|
                \_ ->
                    let
                        result : ( Model.Model, Maybe Encode.Value )
                        result =
                            Accounts.add
                                { initialModel
                                    | authState = SignedOut
                                    , storageMode = LocalOnly
                                    , currentLedgerId = "local"
                                    , newAccountName = "  Caja  "
                                }

                        updatedModel : Model.Model
                        updatedModel =
                            Tuple.first result

                        payload : Maybe Encode.Value
                        payload =
                            Tuple.second result
                    in
                    Expect.all
                        [ \_ -> Expect.equal "" updatedModel.newAccountName
                        , \_ -> Expect.equal "" updatedModel.accountError
                        , \_ -> expectEncodedString "ledgerId" "local" payload
                        , \_ -> expectEncodedString "name" "Caja" payload
                        ]
                        ()
            , test "requires sign-in when cloud synced without an auth user" <|
                \_ ->
                    let
                        result : ( Model.Model, Maybe Encode.Value )
                        result =
                            Accounts.add
                                { initialModel
                                    | authState = SignedOut
                                    , storageMode = CloudSynced
                                    , currentLedgerId = "ledger-1"
                                    , newAccountName = "Caja"
                                }

                        updatedModel : Model.Model
                        updatedModel =
                            Tuple.first result

                        payload : Maybe Encode.Value
                        payload =
                            Tuple.second result
                    in
                    Expect.all
                        [ \_ -> Expect.equal Nothing payload
                        , \_ -> Expect.equal "Ingresa con Google para guardar cuentas en el libro contable." updatedModel.accountError
                        ]
                        ()
            ]
        , describe "ledgers"
            [ test "select clears loaded data and marks the ledger loading" <|
                \_ ->
                    let
                        selected : Model.Model
                        selected =
                            Ledgers.select "ledger-2"
                                { initialModel
                                    | ledgers =
                                        [ { id = "ledger-2", name = "Trabajo", ownerUid = "owner", members = [], invitedEmails = [] } ]
                                    , expenses = [ sampleMovement ]
                                    , accounts = [ sampleAccount ]
                                    , error = "old"
                                    , accountError = "old"
                                    , ledgerError = "old"
                                }
                    in
                    Expect.all
                        [ \model -> Expect.equal "ledger-2" model.currentLedgerId
                        , \model -> Expect.equal "Trabajo" model.ledgerName
                        , \model -> Expect.equal Loading model.ledgerLoadState
                        , \model -> Expect.equal [] model.expenses
                        , \model -> Expect.equal [] model.accounts
                        , \model -> Expect.equal "" model.ledgerError
                        ]
                        selected
            , test "invites collaborators with normalized email" <|
                \_ ->
                    let
                        result : ( Model.Model, Maybe Encode.Value )
                        result =
                            Ledgers.inviteGuest
                                { initialModel
                                    | storageMode = CloudSynced
                                    , currentLedgerId = "ledger-1"
                                    , inviteEmail = "  USER@Example.COM  "
                                }

                        updatedModel : Model.Model
                        updatedModel =
                            Tuple.first result

                        payload : Maybe Encode.Value
                        payload =
                            Tuple.second result
                    in
                    Expect.all
                        [ \_ -> Expect.equal "" updatedModel.inviteEmail
                        , \_ -> Expect.equal "" updatedModel.ledgerError
                        , \_ -> expectEncodedString "ledgerId" "ledger-1" payload
                        , \_ -> expectEncodedString "email" "user@example.com" payload
                        ]
                        ()
            ]
        , test "ensureSelectedAccount ignores deleted accounts" <|
            \_ ->
                let
                    updatedModel : Model.Model
                    updatedModel =
                        Model.ensureSelectedAccount
                            { initialModel
                                | accounts =
                                    [ { id = "deleted", name = "Vieja", deletedAt = Just "deleted" }
                                    , { id = "active", name = "Caja", deletedAt = Nothing }
                                    ]
                                , form = { modelForm | accountId = "deleted" }
                            }
                in
                Expect.equal "active" updatedModel.form.accountId
        , test "saving a related payment links the provider rather than the invoice" <|
            \_ ->
                let
                    result : ( Model.Model, Cmd Never )
                    result =
                        Movements.handleGeneratedId movementsConfig
                            (Encode.string "pay-1")
                            { initialModel
                                | accounts = [ sampleAccount ]
                                , expenses = [ sampleInvoice ]
                                , exchangeRate = 1000
                                , form =
                                    { modelForm
                                        | amount = "100"
                                        , accountId = sampleAccount.id
                                        , currency = Accounting.USD
                                        , date = "2026-06-20"
                                        , movementType = Accounting.ExpenseMovement
                                        , relatedToInvoice = True
                                        , description = "Usuario escribió algo"
                                    }
                            }

                    updatedModel : Model.Model
                    updatedModel =
                        Tuple.first result
                in
                case List.filter (\movement -> movement.id == "pay-1") updatedModel.expenses of
                    [ payment ] ->
                        Expect.all
                            [ \movement -> Expect.equal (Just "Pago a proveedor · Fábrica") movement.description
                            , \movement -> Expect.equal Nothing movement.allocationIntent
                            ]
                            payment

                    _ ->
                        Expect.fail "Expected generated payment movement"
        , test "saving a credit note before its invoice keeps it available for later" <|
            \_ ->
                let
                    result : ( Model.Model, Cmd Never )
                    result =
                        Movements.handleGeneratedId movementsConfig
                            (Encode.string "cn-1")
                            { initialModel
                                | accounts = [ sampleAccount ]
                                , expenses = []
                                , exchangeRate = 1000
                                , form = { creditNoteForm | provider = Provider.New "Fábrica" }
                            }

                    updatedModel : Model.Model
                    updatedModel =
                        Tuple.first result
                in
                Expect.all
                    [ \model -> Expect.equal "" model.error
                    , \model -> Expect.equal (Just (Just { id = "cn-1", name = "Fábrica" })) (List.head model.expenses |> Maybe.map .provider)
                    ]
                    updatedModel
        , test "saving a credit note defaults to the sole provider without manual targets" <|
            \_ ->
                let
                    result : ( Model.Model, Cmd Never )
                    result =
                        Movements.handleGeneratedId movementsConfig
                            (Encode.string "cn-1")
                            { initialModel
                                | accounts = [ sampleAccount ]
                                , expenses = [ sampleInvoice ]
                                , exchangeRate = 1000
                                , form = creditNoteForm
                            }

                    updatedModel : Model.Model
                    updatedModel =
                        Tuple.first result
                in
                case List.filter (\movement -> movement.id == "cn-1") updatedModel.expenses of
                    [ creditNote ] ->
                        Expect.all
                            [ \movement -> Expect.equal Nothing movement.allocationIntent
                            , \movement -> Expect.equal sampleInvoice.provider movement.provider
                            , \_ -> Expect.equal "" updatedModel.error
                            ]
                            creditNote

                    _ ->
                        Expect.fail "Expected generated credit note movement"
        , test "saving an unassigned invoice with multiple providers requires a selection" <|
            \_ ->
                let
                    invoices : List Accounting.Movement
                    invoices =
                        [ sampleInvoice, { sampleInvoice | id = "inv-2", provider = Just { id = "shop", name = "Comercio" } } ]

                    model : Model.Model
                    model =
                        Movements.handleGeneratedId movementsConfig
                            (Encode.string "new-invoice")
                            { initialModel
                                | accounts = [ sampleAccount ]
                                , expenses = invoices
                                , exchangeRate = 1000
                                , form = { creditNoteForm | movementType = Accounting.SupplierInvoiceMovement }
                            }
                            |> Tuple.first
                in
                Expect.all
                    [ \actual -> Expect.equal "Selecciona o ingresa un proveedor." actual.error
                    , \actual -> Expect.equal invoices actual.expenses
                    ]
                    model
        , test "saves a named provider and invoice number through event round-trip without a description" <|
            \_ ->
                let
                    model : Model.Model
                    model =
                        Movements.handleGeneratedId movementsConfig
                            (Encode.string "new-invoice")
                            { initialModel
                                | accounts = [ sampleAccount ]
                                , exchangeRate = 1000
                                , form =
                                    { creditNoteForm
                                        | movementType = Accounting.SupplierInvoiceMovement
                                        , documentNumber = "  F-002  "
                                        , description = "Old description"
                                        , provider = Provider.New "  Fábrica  "
                                    }
                            }
                            |> Tuple.first
                in
                case model.events |> List.map Events.eventEncoder |> List.filterMap (Decode.decodeValue Events.eventDecoder >> Result.toMaybe) |> Projector.projectEvents of
                    [ invoice ] ->
                        Expect.all
                            [ \actual -> Expect.equal (Just { id = "new-invoice", name = "Fábrica" }) actual.provider
                            , \actual -> Expect.equal (Just "F-002") actual.documentNumber
                            , \actual -> Expect.equal Nothing actual.description
                            ]
                            invoice

                    _ ->
                        Expect.fail "Expected one invoice after decoding and replaying events"
        , test "legacy documents inherit the first recorded provider, not the alphabetically first or pending provider" <|
            \_ ->
                let
                    invoices : List Accounting.Movement
                    invoices =
                        [ { sampleInvoice | id = "old-invoice", provider = Nothing }
                        , { sampleInvoice | id = "old-credit", movementType = Accounting.SupplierCreditNoteMovement, provider = Nothing }
                        , { sampleInvoice | id = "explicit", provider = Just { id = "a", name = "Alfa" } }
                        ]

                    model : Model.Model
                    model =
                        { initialModel
                            | events = [ providerEvent 0 "pending" "Otro", providerEvent 8 "a" "Alfa", providerEvent 3 "z" "Zeta" ]
                            , expenses = invoices
                            , accounts = [ sampleAccount ]
                        }

                    expected : List ( String, Maybe String )
                    expected =
                        [ ( "explicit", Just "a" ), ( "old-credit", Just "z" ), ( "old-invoice", Just "z" ) ]
                in
                Expect.all
                    [ \_ ->
                        Model.visibleInvoiceMovements model
                            |> List.map (\movement -> ( movement.id, Maybe.map .id movement.provider ))
                            |> List.sortBy Tuple.first
                            |> Expect.equal expected
                    , \_ -> Expect.equal invoices model.expenses
                    ]
                    ()
        , test "saving unrelated edits to a legacy invoice does not store its inherited provider" <|
            \_ ->
                let
                    oldInvoice : Accounting.Movement
                    oldInvoice =
                        { sampleInvoice | id = "old-invoice", provider = Nothing }

                    editing : Model.Model
                    editing =
                        Movements.edit oldInvoice.id
                            { initialModel
                                | accounts = [ sampleAccount ]
                                , events = [ providerEvent 3 "z" "Zeta", providerEvent 8 "a" "Alfa" ]
                                , expenses = [ oldInvoice ]
                                , exchangeRate = 1000
                            }
                            |> Tuple.first

                    saved : Model.Model
                    saved =
                        Movements.handleGeneratedId movementsConfig (Encode.string "edit-event") editing |> Tuple.first
                in
                Expect.all
                    [ \_ -> Expect.equal (Just { id = "z", name = "Zeta" }) (Model.inheritedProviderForEdit editing)
                    , \_ -> Expect.equal "" saved.error
                    , \_ -> Expect.equal (Just Nothing) (List.head saved.events |> Maybe.map Events.providerFor)
                    ]
                    ()
        , test "old payments inherit a provider only when their linked invoices agree" <|
            \_ ->
                let
                    factoryInvoice : Accounting.Movement
                    factoryInvoice =
                        { sampleInvoice | id = "factory-invoice" }

                    otherInvoice : Accounting.Movement
                    otherInvoice =
                        { sampleInvoice | id = "other-invoice", provider = Just { id = "other", name = "Otro" } }

                    payment : Accounting.Movement
                    payment =
                        { sampleMovement | relatedToInvoice = True }

                    singleIntent : Maybe Allocation.AllocationIntent
                    singleIntent =
                        (Accounting.toggleAllocationTarget factoryInvoice.id True modelForm).allocationIntent

                    multipleIntent : Maybe Allocation.AllocationIntent
                    multipleIntent =
                        (Accounting.toggleAllocationTarget otherInvoice.id True { modelForm | allocationIntent = singleIntent }).allocationIntent

                    raw : List Accounting.Movement
                    raw =
                        [ factoryInvoice, otherInvoice, { payment | id = "known", allocationIntent = singleIntent }, { payment | id = "ambiguous", allocationIntent = multipleIntent } ]
                in
                Model.settlementMovements { initialModel | expenses = raw, accounts = [ sampleAccount ] }
                    |> List.drop 2
                    |> List.map .provider
                    |> Expect.equal [ factoryInvoice.provider, Nothing ]
        , test "old payments use the sole provider even when their invoice link no longer exists" <|
            \_ ->
                let
                    payment : Accounting.Movement
                    payment =
                        { sampleMovement
                            | movementType = Accounting.ExpenseMovement
                            , inputCurrency = Accounting.USD
                            , inputAmount = 100
                            , allocationIntent = (Accounting.toggleAllocationTarget "missing-invoice" True modelForm).allocationIntent
                        }

                    raw : List Accounting.Movement
                    raw =
                        [ sampleInvoice, payment ]

                    model : Model.Model
                    model =
                        { initialModel | expenses = raw, accounts = [ sampleAccount ] }

                    settled : List Accounting.Movement
                    settled =
                        Model.settlementMovements model
                in
                Expect.all
                    [ \_ ->
                        InvoiceAllocation.allocate settled
                            |> List.map (\allocation -> ( allocation.sourceMovementId, allocation.targetMovementId ))
                            |> Expect.equal [ ( payment.id, sampleInvoice.id ) ]
                    , \_ -> Expect.equal raw model.expenses
                    , \_ ->
                        Accounting.movementToForm payment
                            |> .relatedToInvoice
                            |> Expect.equal True
                    ]
                    ()
        , test "deactivated accounts contribute neither cash nor settlements while view filters do not change totals" <|
            \_ ->
                let
                    payment : Accounting.Movement
                    payment =
                        { sampleMovement
                            | accountId = "inactive"
                            , inputCurrency = Accounting.USD
                            , inputAmount = 100
                            , ars = -100000
                            , usd = -100
                            , provider = sampleInvoice.provider
                            , relatedToInvoice = True
                        }

                    model : Model.Model
                    model =
                        { initialModel
                            | accounts = [ sampleAccount, { id = "inactive", name = "Inactive", deletedAt = Just "2026-06-20" } ]
                            , expenses = [ sampleInvoice, payment, { payment | id = "unknown-account", accountId = "missing" } ]
                        }

                    totals : LedgerTotals.Totals
                    totals =
                        LedgerTotals.build (Model.settlementMovements { model | hiddenAccountIds = [ sampleAccount.id ] })
                in
                Expect.all
                    [ \_ -> Expect.equal [] (Model.visibleCashflowMovements model)
                    , \_ -> Expect.equal [ sampleInvoice.id ] (List.map (.movement >> .id) totals.invoiceReport.rows)
                    , \_ -> Expect.equal [] totals.invoiceReport.allocations
                    , \_ -> Expect.within (Expect.Absolute 0.0001) 0 totals.cashOnHand.usd
                    , \_ -> Expect.within (Expect.Absolute 0.0001) -100 totals.netPosition.usd
                    ]
                    ()
        , test "ensureLocalLedger activates the browser-local ledger" <|
            \_ ->
                let
                    updatedModel : Model.Model
                    updatedModel =
                        Ledger.ensureLocalLedger LocalOnly
                            { initialModel
                                | currentLedgerId = ""
                                , storageMode = CloudSynced
                                , ledgerLoadState = Loading
                            }
                in
                Expect.all
                    [ \model -> Expect.equal Ledger.localLedgerId model.currentLedgerId
                    , \model -> Expect.equal Ledger.localLedgerName model.ledgerName
                    , \model -> Expect.equal LocalOnly model.storageMode
                    , \model -> Expect.equal Loaded model.ledgerLoadState
                    ]
                    updatedModel
        ]


expectEncodedString : String -> String -> Maybe Encode.Value -> Expect.Expectation
expectEncodedString field expected maybePayload =
    case maybePayload of
        Just payload ->
            Decode.decodeValue (Decode.field field Decode.string) payload
                |> Expect.equal (Ok expected)

        Nothing ->
            Expect.fail ("Expected payload with field " ++ field)


initialModel : Model.Model
initialModel =
    Model.initial


modelForm : Accounting.Form
modelForm =
    Model.initial.form


creditNoteForm : Accounting.Form
creditNoteForm =
    { modelForm
        | amount = "40"
        , accountId = sampleAccount.id
        , currency = Accounting.USD
        , date = "2026-06-20"
        , movementType = Accounting.SupplierCreditNoteMovement
        , documentNumber = "NC-001"
        , provider = Provider.Unselected
    }


sampleAccount : Accounting.Account
sampleAccount =
    { id = "cash", name = "Caja", deletedAt = Nothing }


movementsConfig : Movements.Config Never
movementsConfig =
    { generateExpenseId = Cmd.none
    , appendEvent = \_ _ -> Cmd.none
    , saveLastAccount = \_ _ -> Cmd.none
    }


providerEvent : Int -> String -> String -> Events.Event
providerEvent sequence providerId providerName =
    Events.MovementCreatedEvent sequence
        { id = "invoice-" ++ providerId
        , movementType = Accounting.SupplierInvoiceMovement
        , description = Nothing
        , accountId = sampleAccount.id
        , accountName = sampleAccount.name
        , inputAmount = 100
        , inputCurrency = Accounting.USD
        , exchangeRate = 1000
        , ars = -100000
        , usd = -100
        , date = "2026-06-16"
        , relatedToInvoice = False
        , documentNumber = Nothing
        , provider = Just { id = providerId, name = providerName }
        , allocationIntent = Nothing
        }


sampleInvoice : Accounting.Movement
sampleInvoice =
    { id = "inv-1"
    , movementType = Accounting.SupplierInvoiceMovement
    , description = Nothing
    , accountId = "cash"
    , accountName = "Caja"
    , inputAmount = 100
    , inputCurrency = Accounting.USD
    , exchangeRate = 1000
    , ars = -100000
    , usd = -100
    , date = "2026-06-16"
    , deletedAt = Nothing
    , relatedToInvoice = False
    , documentNumber = Just "F-001"
    , provider = Just { id = "factory", name = "Fábrica" }
    , allocationIntent = Nothing
    }


sampleMovement : Accounting.Movement
sampleMovement =
    { id = "movement-1"
    , movementType = Accounting.ExpenseMovement
    , description = Just "Pago"
    , accountId = "cash"
    , accountName = "Caja"
    , inputAmount = 1
    , inputCurrency = Accounting.ARS
    , exchangeRate = 1000
    , ars = -1
    , usd = -0.001
    , date = "2026-06-16"
    , deletedAt = Nothing
    , relatedToInvoice = False
    , documentNumber = Nothing
    , provider = Nothing
    , allocationIntent = Nothing
    }
