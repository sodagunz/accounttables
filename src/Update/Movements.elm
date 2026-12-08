module Update.Movements exposing
    ( Config
    , cancelEdit
    , delete
    , edit
    , handleEventsLoaded
    , handleGeneratedId
    , requestId
    )

import Accounting
import Events
import Json.Decode as Decode
import Model exposing (Model)
import Projector
import Provider


type alias Config msg =
    { generateExpenseId : Cmd msg
    , appendEvent : String -> Events.Event -> Cmd msg
    , saveLastAccount : String -> String -> Cmd msg
    }


requestId : Config msg -> Model -> ( Model, Cmd msg )
requestId config model =
    ( model, config.generateExpenseId )


handleGeneratedId : Config msg -> Decode.Value -> Model -> ( Model, Cmd msg )
handleGeneratedId config value model =
    case Decode.decodeValue Decode.string value of
        Ok movementId ->
            createOrUpdateMovement config movementId model

        Err error ->
            ( { model | error = Decode.errorToString error }, Cmd.none )


createOrUpdateMovement : Config msg -> String -> Model -> ( Model, Cmd msg )
createOrUpdateMovement config movementId model =
    let
        readyModel : Model
        readyModel =
            Model.ensureSelectedAccount model
    in
    case Accounting.buildMovement readyModel.exchangeRate movementId (Model.activeAccounts readyModel) readyModel.form of
        Ok movement ->
            case resolveMovementProvider readyModel movement of
                Ok identified ->
                    persistMovement config readyModel (withRelatedDescription identified)

                Err error ->
                    ( { readyModel | error = error }, Cmd.none )

        Err error ->
            ( { readyModel | error = error }, Cmd.none )


resolveMovementProvider : Model -> Accounting.Movement -> Result String Accounting.Movement
resolveMovementProvider model movement =
    if not (Accounting.isInvoiceMovement movement || Accounting.isInvoiceRelatedCashflow movement) then
        Ok movement

    else if model.form.provider == Provider.Unselected && Model.inheritedProviderForEdit model /= Nothing then
        Ok movement

    else
        let
            selection : Provider.Selection
            selection =
                case ( model.form.provider, Model.suggestedProviderForEdit model ) of
                    ( Provider.Unselected, Just provider ) ->
                        Provider.Existing provider

                    ( current, _ ) ->
                        current
        in
        case Provider.resolve movement.id (Model.availableProviders model) selection of
            Just provider ->
                Ok { movement | provider = Just provider, allocationIntent = Nothing }

            Nothing ->
                Err "Selecciona o ingresa un proveedor."


withRelatedDescription : Accounting.Movement -> Accounting.Movement
withRelatedDescription movement =
    if Accounting.isInvoiceRelatedCashflow movement then
        let
            label : String
            label =
                if movement.movementType == Accounting.ExpenseMovement then
                    "Pago a proveedor"

                else
                    "Reembolso de proveedor"
        in
        { movement | description = Just (label ++ " · " ++ Provider.display movement.provider) }

    else
        movement


persistMovement : Config msg -> Model -> Accounting.Movement -> ( Model, Cmd msg )
persistMovement config readyModel movement =
    let
        eventAndUpdatedModel : ( Events.Event, Model )
        eventAndUpdatedModel =
            case readyModel.form.editingId of
                Just editingId ->
                    let
                        updateEvent : Events.Event
                        updateEvent =
                            Events.MovementUpdatedEvent 0
                                { movementId = editingId
                                , movementType = movement.movementType
                                , description = movement.description
                                , accountId = movement.accountId
                                , accountName = movement.accountName
                                , inputAmount = movement.inputAmount
                                , inputCurrency = movement.inputCurrency
                                , exchangeRate = movement.exchangeRate
                                , ars = movement.ars
                                , usd = movement.usd
                                , date = movement.date
                                , relatedToInvoice = movement.relatedToInvoice
                                , documentNumber = movement.documentNumber
                                , provider = movement.provider
                                , allocationIntent = movement.allocationIntent
                                }

                        updatedMovements : List Accounting.Movement
                        updatedMovements =
                            List.map
                                (\existing ->
                                    if existing.id == editingId then
                                        movement

                                    else
                                        existing
                                )
                                readyModel.expenses
                    in
                    ( updateEvent
                    , { readyModel
                        | events = updateEvent :: readyModel.events
                        , expenses = Model.activeMovements updatedMovements
                      }
                    )

                Nothing ->
                    let
                        createEvent : Events.Event
                        createEvent =
                            Events.MovementCreatedEvent 0
                                { id = movement.id
                                , movementType = movement.movementType
                                , description = movement.description
                                , accountId = movement.accountId
                                , accountName = movement.accountName
                                , inputAmount = movement.inputAmount
                                , inputCurrency = movement.inputCurrency
                                , exchangeRate = movement.exchangeRate
                                , ars = movement.ars
                                , usd = movement.usd
                                , date = movement.date
                                , relatedToInvoice = movement.relatedToInvoice
                                , documentNumber = movement.documentNumber
                                , provider = movement.provider
                                , allocationIntent = movement.allocationIntent
                                }
                    in
                    ( createEvent
                    , { readyModel
                        | events = createEvent :: readyModel.events
                        , expenses = movement :: Model.activeMovements readyModel.expenses
                      }
                    )

        event : Events.Event
        event =
            Tuple.first eventAndUpdatedModel

        updatedModel : Model
        updatedModel =
            Tuple.second eventAndUpdatedModel
    in
    ( { updatedModel
        | form =
            { description = ""
            , amount = ""
            , accountId = readyModel.form.accountId
            , currency = readyModel.form.currency
            , date = readyModel.form.date
            , movementType = readyModel.form.movementType
            , editingId = Nothing
            , relatedToInvoice = False
            , documentNumber = ""
            , provider = Provider.Unselected
            , allocationIntent = Nothing
            }
        , error = ""
      }
    , Cmd.batch
        [ config.appendEvent readyModel.currentLedgerId event
        , config.saveLastAccount readyModel.currentLedgerId readyModel.form.accountId
        ]
    )


delete : Config msg -> String -> Model -> ( Model, Cmd msg )
delete config movementId model =
    let
        event : Events.Event
        event =
            Events.MovementDeletedEvent 0 { movementId = movementId }

        updatedMovements : List Accounting.Movement
        updatedMovements =
            List.map
                (\movement ->
                    if movement.id == movementId then
                        { movement | deletedAt = Just "deleted" }

                    else
                        movement
                )
                model.expenses
    in
    ( { model
        | events = event :: model.events
        , expenses = Model.activeMovements updatedMovements
      }
    , config.appendEvent model.currentLedgerId event
    )


edit : String -> Model -> ( Model, Cmd msg )
edit movementId model =
    case List.head (List.filter (\movement -> movement.id == movementId) model.expenses) of
        Just movement ->
            ( { model
                | form = Accounting.movementToForm movement
                , error = ""
              }
            , Cmd.none
            )

        Nothing ->
            ( { model | error = "No se encontró el gasto a editar" }, Cmd.none )


cancelEdit : Model -> ( Model, Cmd msg )
cancelEdit model =
    ( { model
        | form = Accounting.emptyForm
        , error = ""
      }
        |> Model.ensureSelectedAccount
    , Cmd.none
    )


handleEventsLoaded : Decode.Value -> Model -> ( Model, Cmd msg )
handleEventsLoaded value model =
    case Decode.decodeValue (Decode.list Events.eventDecoder) value of
        Ok events ->
            let
                projectedMovements : List Accounting.Movement
                projectedMovements =
                    Projector.projectEvents events
            in
            ( { model
                | events = events
                , expenses = Model.activeMovements projectedMovements
              }
            , Cmd.none
            )

        Err error ->
            ( { model | error = Decode.errorToString error }, Cmd.none )
