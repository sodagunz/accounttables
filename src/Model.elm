module Model exposing
    ( ColorScheme(..)
    , MigrationState(..)
    , Model
    , StorageMode(..)
    , ViewMode(..)
    , activeAccounts
    , activeAccountsFromList
    , activeMovements
    , availableProviders
    , colorSchemeFromString
    , colorSchemeToString
    , ensureSelectedAccount
    , inheritedProviderForEdit
    , initial
    , ledgerNameFor
    , monthsFor
    , paginationFor
    , resetPages
    , selectedLedgerId
    , settlementMovements
    , suggestedProviderForEdit
    , updatePagination
    , visibleCashflowMovements
    , visibleInvoiceMovements
    )

import Accounting exposing (Account, Currency(..), FilterWindow(..), Form, Movement, SortDirection(..), SortField(..), isCashflowMovement, isInvoiceMovement)
import Api.Dolar exposing (ExchangeRateStatus(..))
import Auth exposing (AuthState(..))
import Dict
import Events exposing (Event)
import InvoiceReport
import Ledger exposing (LoadState(..))
import Pagination
import Provider exposing (Provider)
import Time
import Util.Date exposing (DateDisplay(..))


type alias Model =
    { form : Form
    , storageMode : StorageMode
    , events : List Event
    , expenses : List Movement
    , accounts : List Account
    , ledgers : List Ledger.LedgerSummary
    , currentLedgerId : String
    , ledgerName : String
    , inviteEmail : String
    , ledgerError : String
    , newAccountName : String
    , accountError : String
    , error : String
    , today : String
    , filterWindow : FilterWindow
    , dateDisplay : DateDisplay
    , displayCurrency : Currency
    , sortField : SortField
    , sortDirection : SortDirection
    , exchangeRate : Float
    , exchangeRateDate : String
    , exchangeRateStatus : ExchangeRateStatus
    , zone : Time.Zone
    , authState : AuthState
    , ledgerLoadState : LoadState
    , hiddenAccountIds : List String
    , showInputAmountColumn : Bool
    , showExchangeRateColumn : Bool
    , migrationState : MigrationState
    , viewMode : ViewMode
    , cashflowPagination : Pagination.State
    , invoicePagination : Pagination.State
    , invoiceFilter : InvoiceReport.DocumentFilter
    , movementDetailPath : List String
    , colorScheme : ColorScheme
    }


type StorageMode
    = LocalOnly
    | CloudSynced


type MigrationState
    = NoMigration
    | PreparingMigration
    | ChoosingMigration (List Ledger.LedgerSummary) String
    | UploadingMigration String


type ViewMode
    = CashflowView
    | InvoiceView


type ColorScheme
    = LightScheme
    | DarkScheme


colorSchemeFromString : String -> ColorScheme
colorSchemeFromString value =
    case value of
        "dark" ->
            DarkScheme

        _ ->
            LightScheme


colorSchemeToString : ColorScheme -> String
colorSchemeToString colorScheme =
    case colorScheme of
        LightScheme ->
            "light"

        DarkScheme ->
            "dark"


initial : Model
initial =
    { form = Accounting.emptyForm
    , storageMode = LocalOnly
    , events = []
    , expenses = []
    , accounts = defaultAccounts
    , ledgers = []
    , currentLedgerId = ""
    , ledgerName = ""
    , inviteEmail = ""
    , ledgerError = ""
    , newAccountName = ""
    , accountError = ""
    , error = ""
    , today = ""
    , filterWindow = AllTime
    , dateDisplay = NumericDate
    , displayCurrency = ARS
    , sortField = SortByDate
    , sortDirection = Descending
    , exchangeRate = Accounting.fallbackExchangeRate
    , exchangeRateDate = ""
    , exchangeRateStatus = LoadingRate
    , zone = Time.utc
    , authState = AuthLoading
    , ledgerLoadState = NotLoaded
    , hiddenAccountIds = []
    , showInputAmountColumn = False
    , showExchangeRateColumn = False
    , migrationState = NoMigration
    , viewMode = CashflowView
    , cashflowPagination = Pagination.initial
    , invoicePagination = Pagination.initial
    , invoiceFilter = InvoiceReport.PendingDocuments
    , movementDetailPath = []
    , colorScheme = LightScheme
    }


monthsFor : ViewMode -> Model -> List String
monthsFor viewMode model =
    let
        matches : Movement -> Bool
        matches =
            case viewMode of
                CashflowView ->
                    isCashflowMovement

                InvoiceView ->
                    isInvoiceMovement
    in
    activeMovements model.expenses
        |> List.filter matches
        |> List.map .date
        |> Pagination.monthOptions


paginationFor : ViewMode -> Model -> Pagination.State
paginationFor viewMode model =
    case viewMode of
        CashflowView ->
            model.cashflowPagination

        InvoiceView ->
            model.invoicePagination


updatePagination : ViewMode -> (Pagination.State -> Pagination.State) -> Model -> Model
updatePagination viewMode change model =
    case viewMode of
        CashflowView ->
            { model | cashflowPagination = change model.cashflowPagination }

        InvoiceView ->
            { model | invoicePagination = change model.invoicePagination }


resetPages : Model -> Model
resetPages model =
    model
        |> updatePagination CashflowView (\state -> { state | page = 1 })
        |> updatePagination InvoiceView (\state -> { state | page = 1 })


visibleMovements : Model -> List Movement
visibleMovements model =
    Accounting.filteredMovements { model | expenses = activeMovements model.expenses }
        |> List.filter (\e -> not (List.member e.accountId model.hiddenAccountIds))
        |> Accounting.sortMovements model.sortField model.sortDirection


visibleCashflowMovements : Model -> List Movement
visibleCashflowMovements model =
    visibleMovements model
        |> List.filter isCashflowMovement


visibleInvoiceMovements : Model -> List Movement
visibleInvoiceMovements model =
    visibleMovements model
        |> List.filter isInvoiceMovement
        |> withInheritedProviders model


defaultAccounts : List Account
defaultAccounts =
    []


availableProviders : Model -> List Provider
availableProviders model =
    List.filterMap Events.providerFor model.events
        ++ List.filterMap .provider model.expenses
        |> List.map (\provider -> ( provider.id, provider ))
        |> Dict.fromList
        |> Dict.values
        |> List.sortBy (String.toLower << .name)


firstProvider : Model -> Maybe Provider
firstProvider model =
    let
        ( saved, pending ) =
            List.partition (\event -> Events.eventSequence event > 0) model.events

        firstRecorded : Maybe Provider
        firstRecorded =
            -- Pending events have sequence 0 and are prepended until storage assigns a sequence.
            (List.sortBy Events.eventSequence saved ++ List.reverse pending)
                |> List.filterMap Events.providerFor
                |> List.head
    in
    case firstRecorded of
        Just _ ->
            firstRecorded

        Nothing ->
            List.sortBy .date model.expenses |> List.filterMap .provider |> List.head


withInheritedProviders : Model -> List Movement -> List Movement
withInheritedProviders model movements =
    case firstProvider model of
        Nothing ->
            movements

        Just provider ->
            List.map
                (\movement ->
                    if isInvoiceMovement movement && movement.provider == Nothing then
                        { movement | provider = Just provider }

                    else
                        movement
                )
                movements


settlementMovements : Model -> List Movement
settlementMovements model =
    let
        movements : List Movement
        movements =
            activeMovements model.expenses |> withInheritedProviders model

        documents : List Movement
        documents =
            List.filter isInvoiceMovement movements

        documentsById : Dict.Dict String Movement
        documentsById =
            Dict.fromList (List.map (\document -> ( document.id, document )) documents)

        soleProvider : Maybe Provider
        soleProvider =
            case availableProviders model of
                [ provider ] ->
                    Just provider

                _ ->
                    Nothing
    in
    List.map (inferLegacyProvider soleProvider documents documentsById) movements


inferLegacyProvider : Maybe Provider -> List Movement -> Dict.Dict String Movement -> Movement -> Movement
inferLegacyProvider soleProvider documents documentsById movement =
    if isCashflowMovement movement && movement.provider == Nothing && (movement.relatedToInvoice || movement.allocationIntent /= Nothing) then
        let
            inferred : Maybe Provider
            inferred =
                case soleProvider of
                    Just provider ->
                        Just provider

                    Nothing ->
                        let
                            targetType : Accounting.MovementType
                            targetType =
                                if movement.movementType == Accounting.ExpenseMovement then
                                    Accounting.SupplierInvoiceMovement

                                else
                                    Accounting.SupplierCreditNoteMovement

                            linkedIds : List String
                            linkedIds =
                                Maybe.map .targetIds movement.allocationIntent |> Maybe.withDefault []
                        in
                        if List.isEmpty linkedIds then
                            documents
                                |> List.filter (\document -> document.accountId == movement.accountId && document.movementType == targetType)
                                |> unambiguousProvider

                        else
                            let
                                linked : List Movement
                                linked =
                                    linkedIds |> List.filterMap (\targetId -> Dict.get targetId documentsById)
                            in
                            if List.length linked == List.length linkedIds && List.all (\document -> document.movementType == targetType) linked then
                                unambiguousProvider linked

                            else
                                Nothing
        in
        case inferred of
            Just provider ->
                { movement | provider = Just provider, relatedToInvoice = True }

            Nothing ->
                movement

    else
        movement


unambiguousProvider : List Movement -> Maybe Provider
unambiguousProvider documents =
    case List.head documents |> Maybe.andThen .provider of
        Just provider ->
            if List.all (\document -> Maybe.map .id document.provider == Just provider.id) documents then
                Just provider

            else
                Nothing

        Nothing ->
            Nothing


suggestedProviderForEdit : Model -> Maybe Provider
suggestedProviderForEdit model =
    case model.form.editingId of
        Just movementId ->
            settlementMovements model
                |> List.filter (\movement -> movement.id == movementId)
                |> List.head
                |> Maybe.andThen .provider

        Nothing ->
            Nothing


inheritedProviderForEdit : Model -> Maybe Provider
inheritedProviderForEdit model =
    case model.form.editingId of
        Just movementId ->
            if List.any (\movement -> movement.id == movementId && isInvoiceMovement movement && movement.provider == Nothing) model.expenses then
                firstProvider model

            else
                Nothing

        Nothing ->
            Nothing


activeAccounts : Model -> List Account
activeAccounts model =
    activeAccountsFromList model.accounts


activeAccountsFromList : List Account -> List Account
activeAccountsFromList accounts =
    List.filter (\account -> account.deletedAt == Nothing) accounts


activeMovements : List Movement -> List Movement
activeMovements movements =
    List.filter (\movement -> movement.deletedAt == Nothing) movements


ensureSelectedAccount : Model -> Model
ensureSelectedAccount model =
    if List.any (\account -> account.id == model.form.accountId) (activeAccounts model) then
        model

    else
        case activeAccounts model of
            account :: _ ->
                { model | form = Accounting.setAccount account.id model.form }

            [] ->
                model


selectedLedgerId : Model -> String
selectedLedgerId model =
    if model.currentLedgerId == "" then
        Ledger.localLedgerId

    else
        model.currentLedgerId


ledgerNameFor : String -> List Ledger.LedgerSummary -> String
ledgerNameFor ledgerId ledgers =
    ledgers
        |> List.filter (\ledger -> ledger.id == ledgerId)
        |> List.head
        |> Maybe.map .name
        |> Maybe.withDefault ""
