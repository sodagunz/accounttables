port module Main exposing (Msg, main)

import Accounting exposing (FilterWindow, SortField)
import Api.Dolar exposing (ExchangeRateStatus(..))
import Auth
import Browser
import Browser.Dom
import Config
import Export
import Flags
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Ledger exposing (LoadState(..))
import LedgerTotals
import Model exposing (ColorScheme(..), MigrationState(..), Model)
import Pagination
import Provider
import Task
import Time
import Update.Accounts as Accounts
import Update.Auth as AuthUpdate
import Update.LedgerData as LedgerData
import Update.Ledgers as Ledgers
import Update.Movements as Movements
import Update.Sorting as Sorting
import Util.Date exposing (DateDisplay(..), dateToIso, formatDate)
import View.AllocationDetail as AllocationDetail
import View.App as AppView


type Msg
    = GotToday Time.Zone Time.Posix
    | UpdateDescription String
    | UpdateAmount String
    | UpdateAccount String
    | UpdateCurrency String
    | UpdateDate String
    | UpdateMovementType Accounting.MovementType
    | UpdateRelatedToInvoice Bool
    | UpdateDocumentNumber String
    | SelectProvider Provider.Selection
    | OpenAccountTool
    | SelectFilter FilterWindow
    | SelectMonth String
    | SelectPage String Int Bool
    | PageNavigationFocused
    | SelectDateDisplay DateDisplay
    | SelectDisplayCurrency Accounting.Currency
    | ToggleShowInputAmountColumn
    | ToggleShowExchangeRateColumn
    | SelectSort SortField
    | ExportCsv
    | ExportXlsx
    | ExportInvoicesCsv
    | ExportInvoicesXlsx
    | SignInWithGoogle
    | SignOut
    | AuthStateChanged Decode.Value
    | LedgerLoaded Decode.Value
    | ExchangeRateLoaded Decode.Value
    | AddMovement
    | MovementIdGenerated Decode.Value
    | UpdateNewAccountName String
    | AddAccount
    | DeleteAccount String
    | SelectLedger String
    | UpdateLedgerName String
    | SaveLedgerName
    | UpdateInviteEmail String
    | InviteGuest
    | RemoveGuest String
    | ToggleAccountFilter String
    | DeleteMovement String
    | EditMovement String
    | CancelEdit
    | EventsLoaded Decode.Value
    | LocalMigrationPrepared Decode.Value
    | SelectMigrationLedger String
    | ConfirmLocalMigration
    | SkipLocalMigration
    | ToggleColorScheme
    | SelectViewMode Model.ViewMode
    | ToggleInvoiceCreditFilter
    | InspectMovement String
    | BackFromMovementDetail
    | ToggleMovementDetail String
    | MovementDetailFocused


port exportTable : Encode.Value -> Cmd msg


port signInWithGoogle : () -> Cmd msg


port signOutUser : () -> Cmd msg


port authStateChanged : (Decode.Value -> msg) -> Sub msg


port loadLedgerData : Encode.Value -> Cmd msg


port generateExpenseId : () -> Cmd msg


port expenseIdGenerated : (Decode.Value -> msg) -> Sub msg


port saveAccount : Encode.Value -> Cmd msg


port deleteAccount : Encode.Value -> Cmd msg


port inviteLedgerGuest : Encode.Value -> Cmd msg


port removeLedgerGuest : Encode.Value -> Cmd msg


port updateLedgerName : Encode.Value -> Cmd msg


port saveLastAccountSelection : Encode.Value -> Cmd msg


port saveFilterWindowSelection : String -> Cmd msg


port saveColorSchemeSelection : String -> Cmd msg


port appendEvent : Encode.Value -> Cmd msg


port loadExchangeRate : Encode.Value -> Cmd msg


port focusAccountTool : () -> Cmd msg


port eventsLoaded : (Decode.Value -> msg) -> Sub msg


port ledgerLoaded : (Decode.Value -> msg) -> Sub msg


port exchangeRateLoaded : (Decode.Value -> msg) -> Sub msg


port prepareLocalMigration : () -> Cmd msg


port localMigrationPrepared : (Decode.Value -> msg) -> Sub msg


port mergeLocalLedgerToFirestore : Encode.Value -> Cmd msg


main : Program Decode.Value Model Msg
main =
    Browser.element
        { init = init
        , update = update
        , subscriptions = subscriptions
        , view = view
        }


init : Decode.Value -> ( Model, Cmd Msg )
init flags =
    let
        model : Model
        model =
            Flags.modelFromFlags flags
    in
    ( model
    , Task.perform identity (Task.map2 GotToday Time.here Time.now)
    )


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        GotToday zone posix ->
            let
                today : String
                today =
                    dateToIso zone posix

                updatedModel : Model
                updatedModel =
                    { model
                        | form = Accounting.setDate today model.form
                        , today = today
                        , zone = zone
                        , exchangeRateDate = today
                        , exchangeRateStatus = LoadingRate
                    }
                        |> Model.ensureSelectedAccount
            in
            ( updatedModel
            , requestExchangeRate updatedModel.currentLedgerId today
            )

        UpdateDescription description ->
            ( { model | form = Accounting.setDescription description model.form }, Cmd.none )

        UpdateAmount amount ->
            ( { model | form = Accounting.setAmount (String.trim amount) model.form }, Cmd.none )

        UpdateAccount accountId ->
            ( { model | form = Accounting.setAccount accountId model.form }
            , saveLastAccount model.currentLedgerId accountId
            )

        UpdateCurrency currency ->
            ( { model | form = Accounting.setCurrency (Accounting.currencyFromString currency) model.form }, Cmd.none )

        UpdateDate date ->
            let
                updatedModel : Model
                updatedModel =
                    { model
                        | form = Accounting.setDate date model.form
                        , exchangeRateDate = date
                        , exchangeRateStatus = LoadingRate
                    }
            in
            if date == "" then
                ( updatedModel, Cmd.none )

            else
                ( updatedModel, requestExchangeRate updatedModel.currentLedgerId date )

        UpdateMovementType movementType ->
            ( { model | form = Accounting.setMovementType movementType model.form }, Cmd.none )

        UpdateRelatedToInvoice relatedToInvoice ->
            ( { model | form = Accounting.setRelatedToInvoice relatedToInvoice model.form }, Cmd.none )

        UpdateDocumentNumber documentNumber ->
            ( { model | form = Accounting.setDocumentNumber documentNumber model.form }, Cmd.none )

        SelectProvider provider ->
            let
                form : Accounting.Form
                form =
                    model.form
            in
            ( { model | form = { form | provider = provider }, error = "" }, Cmd.none )

        OpenAccountTool ->
            ( { model | accountError = "" }, focusAccountTool () )

        SelectFilter filterWindow ->
            ( Model.resetPages { model | filterWindow = filterWindow, movementDetailPath = [] }
            , saveFilterWindowSelection (Accounting.filterWindowToString filterWindow)
            )

        SelectMonth month ->
            ( Model.updatePagination model.viewMode (always { month = Just month, page = 1 }) { model | movementDetailPath = [] }
            , Cmd.none
            )

        SelectPage month page fromBottom ->
            ( Model.updatePagination model.viewMode (always { month = Just month, page = page }) { model | movementDetailPath = [] }
            , if fromBottom then
                Browser.Dom.focus "month-navigation" |> Task.attempt (always PageNavigationFocused)

              else
                Cmd.none
            )

        PageNavigationFocused ->
            ( model, Cmd.none )

        SelectDateDisplay dateDisplay ->
            ( { model | dateDisplay = dateDisplay }, Cmd.none )

        SelectDisplayCurrency currency ->
            ( { model | displayCurrency = currency }, Cmd.none )

        ToggleShowInputAmountColumn ->
            ( { model | showInputAmountColumn = not model.showInputAmountColumn }, Cmd.none )

        ToggleShowExchangeRateColumn ->
            ( { model | showExchangeRateColumn = not model.showExchangeRateColumn }, Cmd.none )

        SelectSort sortField ->
            ( Sorting.select sortField model |> Model.resetPages, Cmd.none )

        ExportCsv ->
            ( model, exportVisibleTable Export.Csv model )

        ExportXlsx ->
            ( model, exportVisibleTable Export.Xlsx model )

        ExportInvoicesCsv ->
            ( model, exportInvoices Export.Csv model )

        ExportInvoicesXlsx ->
            ( model, exportInvoices Export.Xlsx model )

        SignInWithGoogle ->
            ( model, signInWithGoogle () )

        SignOut ->
            ( model, signOutUser () )

        AuthStateChanged value ->
            AuthUpdate.handleState authUpdateConfig (Auth.decodeAuthState value) model
                |> resetPaginationOnLedgerChange model.currentLedgerId

        LedgerLoaded value ->
            LedgerData.handleLedgerLoaded value model
                |> resetPaginationOnLedgerChange model.currentLedgerId

        ExchangeRateLoaded value ->
            handleExchangeRateLoaded value model

        AddMovement ->
            case ensureExchangeRateReady model of
                Ok () ->
                    Movements.requestId movementsConfig model

                Err error ->
                    ( { model | error = error }, Cmd.none )

        MovementIdGenerated value ->
            Movements.handleGeneratedId movementsConfig value model

        UpdateNewAccountName name ->
            ( { model | newAccountName = name }, Cmd.none )

        AddAccount ->
            let
                addResult : ( Model, Maybe Encode.Value )
                addResult =
                    Accounts.add model
            in
            ( Tuple.first addResult, payloadCmd saveAccount (Tuple.second addResult) )

        DeleteAccount accountId ->
            let
                deleteResult : ( Model, Maybe Encode.Value )
                deleteResult =
                    Accounts.delete accountId model
            in
            ( Tuple.first deleteResult, payloadCmd deleteAccount (Tuple.second deleteResult) )

        SelectLedger ledgerId ->
            ( Ledgers.select ledgerId { model | movementDetailPath = [], showOnlyInvoiceCredit = False }
            , loadLedgerData (Ledger.encodeLedgerRequest ledgerId)
            )

        UpdateLedgerName name ->
            ( { model | ledgerName = name }, Cmd.none )

        SaveLedgerName ->
            let
                renameResult : ( Model, Maybe Encode.Value )
                renameResult =
                    Ledgers.rename model
            in
            ( Tuple.first renameResult, payloadCmd updateLedgerName (Tuple.second renameResult) )

        UpdateInviteEmail email ->
            ( { model | inviteEmail = email }, Cmd.none )

        InviteGuest ->
            let
                inviteResult : ( Model, Maybe Encode.Value )
                inviteResult =
                    Ledgers.inviteGuest model
            in
            ( Tuple.first inviteResult, payloadCmd inviteLedgerGuest (Tuple.second inviteResult) )

        RemoveGuest uid ->
            let
                removeResult : ( Model, Maybe Encode.Value )
                removeResult =
                    Ledgers.removeGuest uid model
            in
            ( Tuple.first removeResult, payloadCmd removeLedgerGuest (Tuple.second removeResult) )

        ToggleAccountFilter accountId ->
            let
                hidden : List String
                hidden =
                    model.hiddenAccountIds

                updatedHidden : List String
                updatedHidden =
                    if List.member accountId hidden then
                        List.filter (\id -> id /= accountId) hidden

                    else
                        accountId :: hidden
            in
            ( Model.resetPages { model | hiddenAccountIds = updatedHidden, movementDetailPath = [] }, Cmd.none )

        DeleteMovement movementId ->
            Movements.delete movementsConfig movementId model

        EditMovement movementId ->
            case List.head (List.filter (\movement -> movement.id == movementId) model.expenses) of
                Just movement ->
                    let
                        ( updatedModel, cmd ) =
                            Movements.edit movementId model
                    in
                    ( { updatedModel
                        | exchangeRate = movement.exchangeRate
                        , exchangeRateDate = movement.date
                        , exchangeRateStatus = LoadedRate
                      }
                    , cmd
                    )

                Nothing ->
                    Movements.edit movementId model

        CancelEdit ->
            Movements.cancelEdit model

        EventsLoaded value ->
            Movements.handleEventsLoaded value model

        LocalMigrationPrepared value ->
            LedgerData.handleLocalMigrationPrepared ledgerDataConfig value model

        SelectMigrationLedger ledgerId ->
            case model.migrationState of
                ChoosingMigration ledgers _ ->
                    ( { model | migrationState = ChoosingMigration ledgers ledgerId }, Cmd.none )

                _ ->
                    ( model, Cmd.none )

        ConfirmLocalMigration ->
            case model.migrationState of
                ChoosingMigration _ ledgerId ->
                    ( { model | migrationState = UploadingMigration ledgerId, ledgerLoadState = Loading }
                    , mergeLocalLedgerToFirestore (Ledger.encodeLedgerRequest ledgerId)
                    )

                _ ->
                    ( model, Cmd.none )

        SkipLocalMigration ->
            case model.migrationState of
                ChoosingMigration _ ledgerId ->
                    ( { model | migrationState = NoMigration, ledgerLoadState = Loading }
                    , loadLedgerData (Ledger.encodeLedgerRequest ledgerId)
                    )

                UploadingMigration ledgerId ->
                    ( { model | migrationState = NoMigration, ledgerLoadState = Loading }
                    , loadLedgerData (Ledger.encodeLedgerRequest ledgerId)
                    )

                PreparingMigration ->
                    ( { model | migrationState = NoMigration }, Cmd.none )

                NoMigration ->
                    ( model, Cmd.none )

        ToggleColorScheme ->
            let
                nextColorScheme : Model.ColorScheme
                nextColorScheme =
                    case model.colorScheme of
                        LightScheme ->
                            DarkScheme

                        DarkScheme ->
                            LightScheme
            in
            ( { model | colorScheme = nextColorScheme }
            , saveColorSchemeSelection (Model.colorSchemeToString nextColorScheme)
            )

        SelectViewMode viewMode ->
            ( { model | viewMode = viewMode, movementDetailPath = [] }, Cmd.none )

        ToggleInvoiceCreditFilter ->
            ( Model.updatePagination Model.InvoiceView
                (\state -> { state | page = 1 })
                { model | showOnlyInvoiceCredit = not model.showOnlyInvoiceCredit, movementDetailPath = [] }
            , Cmd.none
            )

        InspectMovement movementId ->
            ( { model | movementDetailPath = movementId :: model.movementDetailPath }
            , focusMovementDetail "movement-allocation-detail"
            )

        BackFromMovementDetail ->
            ( { model | movementDetailPath = List.drop 1 model.movementDetailPath }
            , focusMovementDetail "movement-allocation-detail"
            )

        ToggleMovementDetail movementId ->
            let
                path : List String
                path =
                    if (model.movementDetailPath |> List.reverse |> List.head) == Just movementId then
                        []

                    else
                        [ movementId ]
            in
            ( { model | movementDetailPath = path }, focusMovementDetail ("inspect-" ++ movementId) )

        MovementDetailFocused ->
            ( model, Cmd.none )


resetPaginationOnLedgerChange : String -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
resetPaginationOnLedgerChange previousId ( model, cmd ) =
    if previousId == model.currentLedgerId then
        ( model, cmd )

    else
        ( { model | cashflowPagination = Pagination.initial, invoicePagination = Pagination.initial }, cmd )


focusMovementDetail : String -> Cmd Msg
focusMovementDetail elementId =
    Browser.Dom.focus elementId |> Task.attempt (always MovementDetailFocused)


type alias ExchangeRatePayload =
    { status : String
    , date : String
    , sale : Maybe Float
    , source : Maybe String
    , message : Maybe String
    }


exchangeRatePayloadDecoder : Decode.Decoder ExchangeRatePayload
exchangeRatePayloadDecoder =
    Decode.map5 ExchangeRatePayload
        (Decode.field "status" Decode.string)
        (Decode.field "date" Decode.string)
        (Decode.maybe (Decode.field "sale" Decode.float))
        (Decode.maybe (Decode.field "source" Decode.string))
        (Decode.maybe (Decode.field "message" Decode.string))


requestExchangeRate : String -> String -> Cmd Msg
requestExchangeRate ledgerId date =
    loadExchangeRate
        (Encode.object
            [ ( "ledgerId", Encode.string ledgerId )
            , ( "date", Encode.string date )
            , ( "casa", Encode.string "bolsa" )
            ]
        )


handleExchangeRateLoaded : Decode.Value -> Model -> ( Model, Cmd Msg )
handleExchangeRateLoaded value model =
    case Decode.decodeValue exchangeRatePayloadDecoder value of
        Ok payload ->
            if payload.date /= model.form.date then
                ( model, Cmd.none )

            else
                case ( payload.status, payload.sale ) of
                    ( "loaded", Just sale ) ->
                        ( { model
                            | exchangeRate = sale
                            , exchangeRateDate = payload.date
                            , exchangeRateStatus = LoadedRate
                            , error = ""
                          }
                        , Cmd.none
                        )

                    ( "error", _ ) ->
                        ( { model
                            | exchangeRateDate = payload.date
                            , exchangeRateStatus = FailedRate (payload.message |> Maybe.withDefault (failedExchangeRateMessage payload.date))
                          }
                        , Cmd.none
                        )

                    _ ->
                        ( { model
                            | exchangeRateDate = payload.date
                            , exchangeRateStatus = FailedRate (failedExchangeRateMessage payload.date)
                          }
                        , Cmd.none
                        )

        Err error ->
            ( { model | exchangeRateStatus = FailedRate (Decode.errorToString error) }, Cmd.none )


failedExchangeRateMessage : String -> String
failedExchangeRateMessage date =
    "No se pudo cargar la cotización bolsa del " ++ formatDate NumericDate date ++ "."


ensureExchangeRateReady : Model -> Result String ()
ensureExchangeRateReady model =
    if model.form.date == "" then
        Ok ()

    else if model.exchangeRateDate /= model.form.date then
        Err "Todavía no está lista la cotización bolsa para la fecha elegida."

    else
        case model.exchangeRateStatus of
            LoadingRate ->
                Err "Espera a que cargue la cotización bolsa para la fecha elegida."

            FailedRate message ->
                Err message

            LoadedRate ->
                Ok ()


payloadCmd : (Encode.Value -> Cmd Msg) -> Maybe Encode.Value -> Cmd Msg
payloadCmd toCmd payload =
    payload
        |> Maybe.map toCmd
        |> Maybe.withDefault Cmd.none


view : Model -> Html Msg
view model =
    AppView.view (Config.view messages) model


messages : Config.Messages Msg
messages =
    { toggleColorScheme = ToggleColorScheme
    , signIn = SignInWithGoogle
    , signOut = SignOut
    , description = UpdateDescription
    , amount = UpdateAmount
    , account = UpdateAccount
    , createAccount = OpenAccountTool
    , currency = UpdateCurrency
    , date = UpdateDate
    , movementType = UpdateMovementType
    , relatedToInvoice = UpdateRelatedToInvoice
    , documentNumber = UpdateDocumentNumber
    , provider = SelectProvider
    , submitMovement = AddMovement
    , cancelEdit = CancelEdit
    , selectFilter = SelectFilter
    , selectMonth = SelectMonth
    , selectPage = SelectPage
    , toggleAccountFilter = ToggleAccountFilter
    , selectDateDisplay = SelectDateDisplay
    , selectDisplayCurrency = SelectDisplayCurrency
    , toggleShowInputAmountColumn = ToggleShowInputAmountColumn
    , toggleShowExchangeRateColumn = ToggleShowExchangeRateColumn
    , selectSort = SelectSort
    , exportCsv = ExportCsv
    , exportXlsx = ExportXlsx
    , exportInvoicesCsv = ExportInvoicesCsv
    , exportInvoicesXlsx = ExportInvoicesXlsx
    , selectViewMode = SelectViewMode
    , toggleInvoiceCreditFilter = ToggleInvoiceCreditFilter
    , inspectMovement = InspectMovement
    , backFromMovementDetail = BackFromMovementDetail
    , toggleMovementDetail = ToggleMovementDetail
    , deleteMovement = DeleteMovement
    , editMovement = EditMovement
    , selectLedger = SelectLedger
    , ledgerName = UpdateLedgerName
    , saveLedgerName = SaveLedgerName
    , inviteEmail = UpdateInviteEmail
    , invite = InviteGuest
    , removeGuest = RemoveGuest
    , accountName = UpdateNewAccountName
    , addAccount = AddAccount
    , deleteAccount = DeleteAccount
    , selectMigrationLedger = SelectMigrationLedger
    , confirmLocalMigration = ConfirmLocalMigration
    , skipLocalMigration = SkipLocalMigration
    }


ports : Config.Ports Msg
ports =
    { mergeLocalLedgerToFirestore = mergeLocalLedgerToFirestore
    , prepareLocalMigration = prepareLocalMigration
    , loadLedgerData = loadLedgerData
    , generateExpenseId = generateExpenseId
    , appendEvent = appendEvent
    , saveLastAccount = saveLastAccount
    }


ledgerDataConfig : LedgerData.Config Msg
ledgerDataConfig =
    Config.ledgerData ports


authUpdateConfig : AuthUpdate.Config Msg
authUpdateConfig =
    Config.authUpdate ports


movementsConfig : Movements.Config Msg
movementsConfig =
    Config.movements ports


exportVisibleTable : Export.Format -> Model -> Cmd Msg
exportVisibleTable format model =
    exportTable
        (Export.tablePayload format
            model.dateDisplay
            model.today
            (Model.activeAccounts model)
            (Model.visibleCashflowMovements model |> exportMonth Model.CashflowView model)
            (LedgerTotals.build (Model.settlementMovements model))
        )


exportInvoices : Export.Format -> Model -> Cmd Msg
exportInvoices format model =
    let
        totals : LedgerTotals.Totals
        totals =
            LedgerTotals.build (Model.settlementMovements model)

        invoices : List Accounting.Movement
        invoices =
            Model.visibleInvoiceMovements model |> exportMonth Model.InvoiceView model

        matchingInvoices : List Accounting.Movement
        matchingInvoices =
            if model.showOnlyInvoiceCredit then
                LedgerTotals.invoiceRowsFor invoices totals
                    |> List.filter AllocationDetail.hasInvoiceCredit
                    |> List.map .movement

            else
                invoices
    in
    exportTable (Export.invoiceTablePayload format model.dateDisplay model.today matchingInvoices totals)


exportMonth : Model.ViewMode -> Model -> List Accounting.Movement -> List Accounting.Movement
exportMonth viewMode model =
    Pagination.rowsInMonth model.filterWindow (Model.monthsFor viewMode model) (Model.paginationFor viewMode model) .date


subscriptions : Model -> Sub Msg
subscriptions _ =
    Sub.batch
        [ authStateChanged AuthStateChanged
        , ledgerLoaded LedgerLoaded
        , exchangeRateLoaded ExchangeRateLoaded
        , expenseIdGenerated MovementIdGenerated
        , eventsLoaded EventsLoaded
        , localMigrationPrepared LocalMigrationPrepared
        ]


saveLastAccount : String -> String -> Cmd Msg
saveLastAccount ledgerId accountId =
    if ledgerId == "" || accountId == "" then
        Cmd.none

    else
        saveLastAccountSelection
            (Encode.object
                [ ( "ledgerId", Encode.string ledgerId )
                , ( "accountId", Encode.string accountId )
                ]
            )
