module Export exposing (Format(..), invoiceTablePayload, tablePayload)

import Accounting exposing (Account, Currency(..), MoneyTotal, Movement, MovementType(..), descriptionDisplay, movementsFor, summarizeMoney)
import InvoiceReport
import Json.Encode as Encode
import LedgerTotals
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


tablePayload : Format -> DateDisplay -> String -> List Account -> List Movement -> LedgerTotals.Totals -> Encode.Value
tablePayload format dateDisplay today accounts movements totals =
    Encode.object
        [ ( "format", Encode.string (formatToString format) )
        , ( "filename", Encode.string (filename format today) )
        , ( "sheetName", Encode.string "Gastos" )
        , ( "headers", Encode.list Encode.string headers )
        , ( "rows", Encode.list rowEncoder (movementRows dateDisplay movements ++ subtotalRows accounts totals) )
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


subtotalRows : List Account -> LedgerTotals.Totals -> List TableRow
subtotalRows accounts totals =
    historicalHeading
        :: List.map (\account -> totalRow ("Subtotal " ++ account.name) "subtotal" (summarizeMoney (movementsFor account totals.cashflows))) accounts
        ++ [ totalRow "Saldo pendiente (facturas)" "subtotal" totals.invoiceReport.summary.payable
           , totalRow "Saldo de caja" "subtotal" totals.cashOnHand
           , totalRow "Posición neta" "total" totals.netPosition
           ]


historicalHeading : TableRow
historicalHeading =
    { label = "summary", cells = [ LedgerTotals.heading ] }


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


invoiceTablePayload : Format -> DateDisplay -> String -> List Movement -> LedgerTotals.Totals -> Encode.Value
invoiceTablePayload format dateDisplay today invoices totals =
    Encode.object
        [ ( "format", Encode.string (formatToString format) )
        , ( "filename", Encode.string (invoicesFilename format today) )
        , ( "sheetName", Encode.string "Facturas" )
        , ( "headers", Encode.list Encode.string invoiceHeaders )
        , ( "rows", Encode.list rowEncoder (invoiceRows dateDisplay (LedgerTotals.invoiceRowsFor invoices totals) ++ invoiceSummaryRows totals) )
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


invoiceSummaryRows : LedgerTotals.Totals -> List TableRow
invoiceSummaryRows totals =
    let
        summary : InvoiceReport.Summary
        summary =
            totals.invoiceReport.summary
    in
    [ historicalHeading
    , summaryRow "Total facturas" summary.facturasTotal
    , summaryRow "Total notas de crédito" summary.creditNotesTotal
    , summaryRow "Total documentos" summary.documentsTotal
    , summaryRow summary.settlementContributionLabel summary.settlementContribution
    , summaryRow "Saldo pendiente" summary.payable
    , summaryRow "Saldo de caja" totals.cashOnHand
    , summaryRow "Posición neta" totals.netPosition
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
