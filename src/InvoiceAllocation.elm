module InvoiceAllocation exposing
    ( Allocation
    , AllocationKind(..)
    , DocumentSettlement
    , DocumentStatus(..)
    , allocate
    , creditNoteSettlementFor
    , invoiceSettlementFor
    , resolveAutoTargets
    )

import Accounting exposing (Currency(..), Movement, MovementType(..))
import Allocation exposing (AllocationIntent, AllocationStrategy(..), AutoSelectionReason(..), TargetSelectionSource(..))


type AllocationKind
    = ExpenseToInvoice
    | IncomeToCreditNote
    | CreditNoteToInvoice


type DocumentStatus
    = Pending
    | PartiallySettled
    | FullySettled
    | OverSettled


type alias Allocation =
    { kind : AllocationKind
    , sourceMovementId : String
    , targetMovementId : String
    , amountInSourceCurrency : Float
    , sourceCurrency : Currency
    , amountInTargetCurrency : Float
    , targetCurrency : Currency
    , targetSelectionSource : TargetSelectionSource
    , strategy : AllocationStrategy
    }


type alias DocumentSettlement =
    { movementId : String
    , currency : Currency
    , nominalAmount : Float
    , allocatedAmount : Float
    , remainingDue : Float
    , status : DocumentStatus
    }


allocate : List Movement -> List Allocation
allocate movements =
    let
        activeMovements : List Movement
        activeMovements =
            List.filter (\movement -> movement.deletedAt == Nothing) movements

        incomeRefundAllocations : List Allocation
        incomeRefundAllocations =
            activeMovements
                |> List.filter (\movement -> movement.movementType == IncomeMovement)
                |> sortSources
                |> List.foldl
                    (\source allocations ->
                        allocations ++ allocateCashflowSource activeMovements allocations IncomeToCreditNote SupplierCreditNoteMovement source
                    )
                    []

        creditNoteOffsetAllocations : List Allocation
        creditNoteOffsetAllocations =
            activeMovements
                |> List.filter (\movement -> movement.movementType == SupplierCreditNoteMovement)
                |> sortSources
                |> List.foldl
                    (\source allocations ->
                        allocations ++ allocateCreditNoteSource activeMovements allocations source
                    )
                    incomeRefundAllocations
                |> List.drop (List.length incomeRefundAllocations)

        allocationsBeforeExpenses : List Allocation
        allocationsBeforeExpenses =
            incomeRefundAllocations ++ creditNoteOffsetAllocations

        expensePaymentAllocations : List Allocation
        expensePaymentAllocations =
            activeMovements
                |> List.filter (\movement -> movement.movementType == ExpenseMovement)
                |> sortSources
                |> List.foldl
                    (\source allocations ->
                        allocations ++ allocateCashflowSource activeMovements allocations ExpenseToInvoice SupplierInvoiceMovement source
                    )
                    allocationsBeforeExpenses
                |> List.drop (List.length allocationsBeforeExpenses)
    in
    allocationsBeforeExpenses ++ expensePaymentAllocations


allocateCashflowSource : List Movement -> List Allocation -> AllocationKind -> MovementType -> Movement -> List Allocation
allocateCashflowSource activeMovements existingAllocations kind targetType source =
    allocateSource activeMovements existingAllocations kind targetType (abs source.inputAmount) source


allocateCreditNoteSource : List Movement -> List Allocation -> Movement -> List Allocation
allocateCreditNoteSource activeMovements existingAllocations source =
    let
        nominalCredit : Float
        nominalCredit =
            abs source.inputAmount

        refundedCredit : Float
        refundedCredit =
            existingAllocations
                |> List.filter (\allocation -> allocation.kind == IncomeToCreditNote && allocation.targetMovementId == source.id)
                |> List.foldl (\allocation total -> total + allocation.amountInTargetCurrency) 0

        availableCredit : Float
        availableCredit =
            max 0 (nominalCredit - refundedCredit)
    in
    allocateSource activeMovements existingAllocations CreditNoteToInvoice SupplierInvoiceMovement availableCredit source


allocateSource : List Movement -> List Allocation -> AllocationKind -> MovementType -> Float -> Movement -> List Allocation
allocateSource activeMovements existingAllocations kind targetType sourceAmount source =
    case source.provider of
        Just _ ->
            if kind == CreditNoteToInvoice || source.relatedToInvoice then
                activeMovements
                    |> List.filter (eligibleTarget kind targetType source)
                    |> sortTargets
                    |> allocateOldestDueFirst existingAllocations
                        kind
                        source
                        { targetSelectionSource = ProviderDynamicTargets, strategy = ProviderOldestDueFirst }
                        sourceAmount

            else
                []

        Nothing ->
            case source.allocationIntent of
                Nothing ->
                    []

                Just intent ->
                    selectedTargetMovements activeMovements kind targetType source intent
                        |> allocateOldestDueFirst existingAllocations kind source intent sourceAmount


selectedTargetMovements : List Movement -> AllocationKind -> MovementType -> Movement -> AllocationIntent -> List Movement
selectedTargetMovements activeMovements kind targetType source intent =
    intent.targetIds
        |> uniqueStrings
        |> List.filterMap (findMovementById activeMovements)
        |> List.filter (eligibleTarget kind targetType source)
        |> sortTargets


eligibleTarget : AllocationKind -> MovementType -> Movement -> Movement -> Bool
eligibleTarget kind targetType source target =
    target.movementType
        == targetType
        && (case source.provider of
                Just provider ->
                    Maybe.map .id target.provider == Just provider.id && target.inputCurrency == source.inputCurrency

                Nothing ->
                    target.provider
                        == Nothing
                        && target.accountId
                        == source.accountId
                        && (kind /= CreditNoteToInvoice || target.inputCurrency == source.inputCurrency)
           )


type alias AllocationMethod fields =
    { fields | targetSelectionSource : TargetSelectionSource, strategy : AllocationStrategy }


allocateOldestDueFirst : List Allocation -> AllocationKind -> Movement -> AllocationMethod fields -> Float -> List Movement -> List Allocation
allocateOldestDueFirst existingAllocations kind source method sourceAmount selectedTargets =
    let
        initialState : AllocationState
        initialState =
            { allocations = existingAllocations
            , sourceAllocations = []
            , remainingSourceAmount = sourceAmount
            }

        allocatedState : AllocationState
        allocatedState =
            List.foldl (allocateTarget kind source method) initialState selectedTargets
    in
    if allocatedState.remainingSourceAmount > toleranceForMovement source source.inputCurrency then
        case surplusTarget source kind selectedTargets of
            Just target ->
                allocatedState.sourceAllocations ++ [ allocationRecord kind source method target allocatedState.remainingSourceAmount ]

            Nothing ->
                allocatedState.sourceAllocations

    else
        allocatedState.sourceAllocations


surplusTarget : Movement -> AllocationKind -> List Movement -> Maybe Movement
surplusTarget source kind sortedTargets =
    case source.provider of
        Nothing ->
            List.head sortedTargets

        Just _ ->
            if kind == IncomeToCreditNote then
                Nothing

            else
                sortedTargets |> List.reverse |> List.head


type alias AllocationState =
    { allocations : List Allocation
    , sourceAllocations : List Allocation
    , remainingSourceAmount : Float
    }


allocateTarget : AllocationKind -> Movement -> AllocationMethod fields -> Movement -> AllocationState -> AllocationState
allocateTarget kind source method target state =
    let
        sourceTolerance : Float
        sourceTolerance =
            toleranceForMovement source source.inputCurrency

        targetTolerance : Float
        targetTolerance =
            toleranceForMovement source target.inputCurrency

        remainingDue : Float
        remainingDue =
            remainingDueFor state.allocations target

        sourceAvailableInTargetCurrency : Float
        sourceAvailableInTargetCurrency =
            convertAmount source.exchangeRate source.inputCurrency target.inputCurrency state.remainingSourceAmount

        amountInTargetCurrency : Float
        amountInTargetCurrency =
            min remainingDue sourceAvailableInTargetCurrency
    in
    if state.remainingSourceAmount <= sourceTolerance || remainingDue <= targetTolerance || amountInTargetCurrency <= targetTolerance then
        state

    else
        let
            amountInSourceCurrency : Float
            amountInSourceCurrency =
                convertAmount source.exchangeRate target.inputCurrency source.inputCurrency amountInTargetCurrency

            allocation : Allocation
            allocation =
                allocationRecord kind source method target amountInSourceCurrency
        in
        { allocations = state.allocations ++ [ allocation ]
        , sourceAllocations = state.sourceAllocations ++ [ allocation ]
        , remainingSourceAmount = max 0 (state.remainingSourceAmount - amountInSourceCurrency)
        }


allocationRecord : AllocationKind -> Movement -> AllocationMethod fields -> Movement -> Float -> Allocation
allocationRecord kind source method target amountInSourceCurrency =
    { kind = kind
    , sourceMovementId = source.id
    , targetMovementId = target.id
    , amountInSourceCurrency = amountInSourceCurrency
    , sourceCurrency = source.inputCurrency
    , amountInTargetCurrency = convertAmount source.exchangeRate source.inputCurrency target.inputCurrency amountInSourceCurrency
    , targetCurrency = target.inputCurrency
    , targetSelectionSource = method.targetSelectionSource
    , strategy = method.strategy
    }


invoiceSettlementFor : List Allocation -> Movement -> DocumentSettlement
invoiceSettlementFor allocations invoice =
    settlementFor invoice
        (allocations
            |> List.filter (\allocation -> allocation.targetMovementId == invoice.id)
            |> List.foldl (\allocation total -> total + allocation.amountInTargetCurrency) 0
        )


resolveAutoTargets : List Movement -> Movement -> Maybe AllocationIntent
resolveAutoTargets movements source =
    if source.provider /= Nothing || not source.relatedToInvoice || source.allocationIntent /= Nothing then
        source.allocationIntent

    else
        autoTargetType source.movementType
            |> Maybe.map
                (\targetType ->
                    let
                        activeMovements : List Movement
                        activeMovements =
                            movements
                                |> List.filter (\movement -> movement.deletedAt == Nothing && movement.id /= source.id)

                        allocations : List Allocation
                        allocations =
                            allocate activeMovements

                        candidates : List Movement
                        candidates =
                            activeMovements
                                |> List.filter (autoEligibleTarget source targetType allocations)
                                |> sortTargets

                        exactMatch : Maybe Movement
                        exactMatch =
                            candidates
                                |> List.filter (exactRemainingDueMatch source allocations)
                                |> List.head

                        targetIds : List String
                        targetIds =
                            case exactMatch of
                                Just target ->
                                    [ target.id ]

                                Nothing ->
                                    List.map .id candidates

                        reason : AutoSelectionReason
                        reason =
                            case ( exactMatch, candidates ) of
                                ( Just _, _ ) ->
                                    AutoExactRemainingDueMatch

                                ( Nothing, [] ) ->
                                    AutoNoCandidates

                                ( Nothing, _ ) ->
                                    AutoAllOpenDocuments
                    in
                    { targetIds = targetIds
                    , targetSelectionSource = AutoSelectedTargets reason
                    , strategy = OldestDueFirstThenOverpayOldest
                    }
                )


autoTargetType : MovementType -> Maybe MovementType
autoTargetType movementType =
    case movementType of
        ExpenseMovement ->
            Just SupplierInvoiceMovement

        IncomeMovement ->
            Just SupplierCreditNoteMovement

        _ ->
            Nothing


autoEligibleTarget : Movement -> MovementType -> List Allocation -> Movement -> Bool
autoEligibleTarget source targetType allocations target =
    -- Legacy save-time links are hints for descriptions and provider inference, not authorization to allocate.
    target.accountId
        == source.accountId
        && target.movementType
        == targetType
        && remainingDueFor allocations target
        > toleranceFor target.inputCurrency source.exchangeRate


exactRemainingDueMatch : Movement -> List Allocation -> Movement -> Bool
exactRemainingDueMatch source allocations target =
    let
        sourceAmountInTargetCurrency : Float
        sourceAmountInTargetCurrency =
            convertAmount source.exchangeRate source.inputCurrency target.inputCurrency (abs source.inputAmount)

        tolerance : Float
        tolerance =
            toleranceFor target.inputCurrency source.exchangeRate
    in
    abs (remainingDueFor allocations target - sourceAmountInTargetCurrency) <= tolerance


creditNoteSettlementFor : List Allocation -> Movement -> DocumentSettlement
creditNoteSettlementFor allocations creditNote =
    let
        refunded : Float
        refunded =
            allocations
                |> List.filter (\allocation -> allocation.kind == IncomeToCreditNote && allocation.targetMovementId == creditNote.id)
                |> List.foldl (\allocation total -> total + allocation.amountInTargetCurrency) 0

        applied : Float
        applied =
            allocations
                |> List.filter (\allocation -> allocation.kind == CreditNoteToInvoice && allocation.sourceMovementId == creditNote.id)
                |> List.foldl (\allocation total -> total + allocation.amountInSourceCurrency) 0
    in
    settlementFor creditNote (refunded + applied)


settlementFor : Movement -> Float -> DocumentSettlement
settlementFor document allocatedAmount =
    let
        nominalAmount : Float
        nominalAmount =
            abs document.inputAmount

        remainingDue : Float
        remainingDue =
            nominalAmount - allocatedAmount
    in
    { movementId = document.id
    , currency = document.inputCurrency
    , nominalAmount = nominalAmount
    , allocatedAmount = allocatedAmount
    , remainingDue = remainingDue
    , status = statusFor (toleranceForMovement document document.inputCurrency) allocatedAmount remainingDue
    }


statusFor : Float -> Float -> Float -> DocumentStatus
statusFor tolerance allocatedAmount remainingDue =
    if allocatedAmount <= tolerance then
        Pending

    else if remainingDue < -tolerance then
        OverSettled

    else if abs remainingDue <= tolerance then
        FullySettled

    else
        PartiallySettled


remainingDueFor : List Allocation -> Movement -> Float
remainingDueFor allocations target =
    abs target.inputAmount - allocatedAmountForTarget allocations target.id


allocatedAmountForTarget : List Allocation -> String -> Float
allocatedAmountForTarget allocations targetMovementId =
    allocations
        |> List.filter (\allocation -> allocation.targetMovementId == targetMovementId)
        |> List.foldl (\allocation total -> total + allocation.amountInTargetCurrency) 0


convertAmount : Float -> Currency -> Currency -> Float -> Float
convertAmount exchangeRate fromCurrency toCurrency amount =
    case ( fromCurrency, toCurrency ) of
        ( ARS, ARS ) ->
            amount

        ( USD, USD ) ->
            amount

        ( ARS, USD ) ->
            amount / exchangeRate

        ( USD, ARS ) ->
            amount * exchangeRate


toleranceForMovement : Movement -> Currency -> Float
toleranceForMovement movement currency =
    case movement.provider of
        Just _ ->
            -- Ignore sub-cent noise without dropping a whole cent.
            0.005

        Nothing ->
            toleranceFor currency movement.exchangeRate


toleranceFor : Currency -> Float -> Float
toleranceFor currency exchangeRate =
    case currency of
        USD ->
            1

        ARS ->
            exchangeRate


sortSources : List Movement -> List Movement
sortSources movements =
    List.sortWith compareByDateThenId movements


sortTargets : List Movement -> List Movement
sortTargets movements =
    List.sortWith compareByDateThenId movements


compareByDateThenId : Movement -> Movement -> Order
compareByDateThenId left right =
    case compare left.date right.date of
        EQ ->
            compare left.id right.id

        order ->
            order


findMovementById : List Movement -> String -> Maybe Movement
findMovementById movements movementId =
    movements
        |> List.filter (\movement -> movement.id == movementId)
        |> List.head


uniqueStrings : List String -> List String
uniqueStrings values =
    List.foldl
        (\value seen ->
            if List.member value seen then
                seen

            else
                seen ++ [ value ]
        )
        []
        values
