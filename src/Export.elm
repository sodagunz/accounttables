module Export exposing (Format(..), invoiceTablePayload, tablePayload)

import Accounting exposing (Account, Currency(..), MoneyTotal, Movement, MovementType(..), descriptionDisplay, movementsFor, summarizeMoney)
import InvoiceReport
import Json.Encode as Encode
import Provider
import Util.Date exposing (DateDisplay, formatDate)
import Util.Format exposing (formatMoney)


type Format
    = Csv
    | Xlsx


type alias TableRow =
    { label : String
    , cells : List String
    }


tablePayload : Format -> DateDisplay -> String -> List Account -> List Movement -> MoneyTotal -> Encode.Value
tablePayload format dateDisplay today accounts movements payable =
    Encode.object
        [ ( "format", Encode.string (formatToString format) )
        , ( "filename", Encode.string (filename format today) )
        , ( "sheetName", Encode.string "Gastos" )
        , ( "headers", Encode.list Encode.string headers )
        , ( "rows", Encode.list rowEncoder (movementRows dateDisplay movements ++ subtotalRows accounts movements payable) )
        ]


formatToString : Format -> String
formatToString format =
    case format of
        Csv ->
            "csv"

        Xlsx ->
            "xlsx"


filename : Format -> String -> String
filename format today =
    "accounttables-gastos-"
        ++ today
        ++ (case format of
                Csv ->
                    ".csv"

                Xlsx ->
                    ".xlsx"
           )


headers : List String
headers =
    [ "Fecha"
    , "Cuenta"
    , "Descripción"
    , "Ingresado"
    , "Cotización (USD/ARS)"
    , "Pesos (ARS)"
    , "Dólar (USD)"
    ]


movementRows : DateDisplay -> List Movement -> List TableRow
movementRows dateDisplay movements =
    List.map (movementRow dateDisplay) movements


movementRow : DateDisplay -> Movement -> TableRow
movementRow dateDisplay movement =
    { label = "movement"
    , cells =
        [ formatDate dateDisplay movement.date
        , movement.accountName
        , descriptionDisplay movement
        , formatMoney movement.inputCurrency movement.inputAmount
        , formatMoney ARS movement.exchangeRate
        , formatMoney ARS movement.ars
        , formatMoney USD movement.usd
        ]
    }


subtotalRows : List Account -> List Movement -> MoneyTotal -> List TableRow
subtotalRows accounts movements payable =
    let
        cashOnHand : MoneyTotal
        cashOnHand =
            summarizeMoney movements

        total : MoneyTotal
        total =
            { ars = cashOnHand.ars + payable.ars
            , usd = cashOnHand.usd + payable.usd
            }
    in
    List.map (\account -> totalRow ("Subtotal " ++ account.name) "subtotal" (summarizeMoney (movementsFor account movements))) accounts
        ++ [ totalRow "Saldo de caja" "subtotal" cashOnHand
           , totalRow "Posición neta" "total" total
           ]


totalRow : String -> String -> MoneyTotal -> TableRow
totalRow labelText label total =
    { label = label
    , cells =
        [ labelText
        , ""
        , ""
        , ""
        , ""
        , formatMoney ARS total.ars
        , formatMoney USD total.usd
        ]
    }


invoiceTablePayload : Format -> DateDisplay -> String -> List Movement -> List Movement -> List Movement -> Encode.Value
invoiceTablePayload format dateDisplay today allMovements invoices relatedCashflows =
    let
        report : InvoiceReport.Report
        report =
            InvoiceReport.build allMovements invoices relatedCashflows
    in
    Encode.object
        [ ( "format", Encode.string (formatToString format) )
        , ( "filename", Encode.string (invoicesFilename format today) )
        , ( "sheetName", Encode.string "Facturas" )
        , ( "headers", Encode.list Encode.string invoiceHeaders )
        , ( "rows", Encode.list rowEncoder (invoiceRows dateDisplay report.rows ++ invoiceSummaryRows report.summary) )
        ]


invoicesFilename : Format -> String -> String
invoicesFilename format today =
    "accounttables-facturas-"
        ++ today
        ++ (case format of
                Csv ->
                    ".csv"

                Xlsx ->
                    ".xlsx"
           )


invoiceHeaders : List String
invoiceHeaders =
    [ "Vencimiento"
    , "Tipo"
    , "Cuenta"
    , "Número"
    , "Proveedor"
    , "Estado"
    , "Ingresado"
    , "Pendiente"
    , "Pesos (ARS)"
    , "Dólar (USD)"
    ]


invoiceRows : DateDisplay -> List InvoiceReport.DocumentRow -> List TableRow
invoiceRows dateDisplay rows =
    List.map (invoiceRow dateDisplay) rows


invoiceRow : DateDisplay -> InvoiceReport.DocumentRow -> TableRow
invoiceRow dateDisplay documentRow =
    let
        movement : Movement
        movement =
            documentRow.movement

        displayAmount : Float
        displayAmount =
            case movement.movementType of
                SupplierInvoiceMovement ->
                    -movement.inputAmount

                SupplierCreditNoteMovement ->
                    movement.inputAmount

                _ ->
                    movement.inputAmount

        typeLabel : String
        typeLabel =
            case movement.movementType of
                SupplierInvoiceMovement ->
                    "Factura"

                SupplierCreditNoteMovement ->
                    "Nota de crédito"

                _ ->
                    ""
    in
    { label = "invoice"
    , cells =
        [ formatDate dateDisplay movement.date
        , typeLabel
        , movement.accountName
        , movement.documentNumber |> Maybe.withDefault ""
        , Provider.display movement.provider
        , documentRow.statusLabel
        , formatMoney movement.inputCurrency displayAmount
        , formatMoney documentRow.settlement.currency documentRow.settlement.remainingDue
        , formatMoney ARS movement.ars
        , formatMoney USD movement.usd
        ]
    }


invoiceSummaryRows : InvoiceReport.Summary -> List TableRow
invoiceSummaryRows summary =
    [ summaryRow "Total facturas" summary.facturasTotal
    , summaryRow "Total notas de crédito" summary.creditNotesTotal
    , summaryRow "Total documentos" summary.documentsTotal
    , summaryRow summary.settlementContributionLabel summary.settlementContribution
    , summaryRow "Saldo pendiente" summary.payable
    ]


summaryRow : String -> MoneyTotal -> TableRow
summaryRow labelText total =
    { label = "summary"
    , cells =
        [ labelText
        , ""
        , ""
        , ""
        , ""
        , ""
        , ""
        , ""
        , formatMoney ARS total.ars
        , formatMoney USD total.usd
        ]
    }


rowEncoder : TableRow -> Encode.Value
rowEncoder row =
    Encode.object
        [ ( "type", Encode.string row.label )
        , ( "cells", Encode.list Encode.string row.cells )
        ]
