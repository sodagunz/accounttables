module LedgerTotals exposing (Totals, build, heading, invoiceRowsFor)

import Accounting exposing (MoneyTotal, Movement, isCashflowMovement, isInvoiceMovement, isInvoiceRelatedCashflow, summarizeMoney)
import Dict
import InvoiceReport


type alias Totals =
    { invoiceReport : InvoiceReport.Report
    , cashflows : List Movement
    , cashOnHand : MoneyTotal
    , netPosition : MoneyTotal
    }


heading : String
heading =
    "Totales históricos del libro"


build : List Movement -> Totals
build movements =
    let
        active : List Movement
        active =
            List.filter (\movement -> movement.deletedAt == Nothing) movements

        cashflows : List Movement
        cashflows =
            List.filter isCashflowMovement active

        report : InvoiceReport.Report
        report =
            InvoiceReport.build active (List.filter isInvoiceMovement active) (List.filter isInvoiceRelatedCashflow cashflows)

        cashOnHand : MoneyTotal
        cashOnHand =
            summarizeMoney cashflows

        payable : MoneyTotal
        payable =
            report.summary.payable
    in
    { invoiceReport = report
    , cashflows = cashflows
    , cashOnHand = cashOnHand
    , netPosition = { ars = cashOnHand.ars + payable.ars, usd = cashOnHand.usd + payable.usd }
    }


invoiceRowsFor : List Movement -> Totals -> List InvoiceReport.DocumentRow
invoiceRowsFor visibleInvoices totals =
    let
        byId : Dict.Dict String InvoiceReport.DocumentRow
        byId =
            totals.invoiceReport.rows
                |> List.map (\row -> ( row.movement.id, row ))
                |> Dict.fromList
    in
    List.filterMap (\movement -> Dict.get movement.id byId) visibleInvoices
