%dw 2.0
output application/json

var fieldServiceTicket = servicemaxRequestData.headerInformation
var qadResponse = queryCallResponseData.Envelope.Body.queryCallDetailResponse.bocallDetail.cah_hist

fun isEmptyOrNull(val) = val == null or (val is Object and sizeOf(val) == 0)

fun isCallInHistory(qad) = !isEmptyOrNull(qad.chm_mstr)

fun canModifyCall(qad) =
  if (!isEmptyOrNull(qad.ca_mstr))
    do {
      var ca = qad.ca_mstr
      var wo = qad.wo_mstr
      ---
      (["CLOSED", "HOLD", "OPEN"] contains upper(ca.ca_status)) and 
      (isEmptyOrNull(wo) or ((wo.wo_status as Number) == 2))
    }
  else false

fun callInHistoryCannotModify(qad) =
  isCallInHistory(qad) and not canModifyCall(qad)

fun headerCheck(qad, ticket) =
  if (!isEmptyOrNull(qad.ca_mstr))
    do {
      var ca = qad.ca_mstr
      ---
      ca.ca_part == ticket.unitNumber and
      (ca.ca_opn_date as Date{format:"yyy-MM-dd"} as String{format:"yyyy-MM-dd"}) == (ticket.serviceDate as LocalDateTime{format:"yyy-MM-dd HH:mm:ss"} as Date as String{format:"yyyy-MM-dd"}) and
      ca.ca_eu_nbr == ticket.endUser and
      ca.ca_assign == ticket.engineerCode
    }
  else if (!isEmptyOrNull(qad.chm_mstr))
    do {
      var chm = qad.chm_mstr
      ---
      chm.chm_part == ticket.unitNumber and
      (chm.chm_opn_date as Date{format:"yyy-MM-dd"} as String{format:"yyyy-MM-dd"}) == (ticket.serviceDate as LocalDateTime{format:"yyy-MM-dd HH:mm:ss"} as Date as String{format:"yyyy-MM-dd"}) and
      chm.chm_eu_nbr == ticket.endUser and
      chm.chm_assign == ticket.engineerCode
    }
  else false

fun headerCheckFailures(qad, ticket) =
  if (!isEmptyOrNull(qad.ca_mstr))
    do {
      var ca = qad.ca_mstr
      ---
      (if (ca.ca_part != ticket.unitNumber) "Unit Number" else "") ++
      (if ((ca.ca_opn_date as Date{format:"yyy-MM-dd"} as String{format:"yyyy-MM-dd"}) != (ticket.serviceDate as LocalDateTime{format:"yyy-MM-dd HH:mm:ss"} as Date as String{format:"yyyy-MM-dd"})) ", Service Date" else "") ++
      (if (ca.ca_eu_nbr != ticket.endUser) ", End User Number" else "") ++
      (if (ca.ca_assign != ticket.engineerCode) ", Engineer Code" else "")
    }
  else if (!isEmptyOrNull(qad.chm_mstr))
    do {
      var chm = qad.chm_mstr
      ---
      (if (chm.chm_part != ticket.unitNumber) "Unit Number" else "") ++
      (if ((chm.chm_opn_date as Date{format:"yyy-MM-dd"} as String{format:"yyyy-MM-dd"}) != (ticket.serviceDate as LocalDateTime{format:"yyy-MM-dd HH:mm:ss"} as Date as String{format:"yyyy-MM-dd"})) ", Service Date" else "") ++
      (if (chm.chm_eu_nbr != ticket.endUser) ", End User Number" else "") ++
      (if (chm.chm_assign != ticket.engineerCode) ", Engineer Code" else "")
    }
  else "Unknown"

fun laborCheck(qad, ticket) =
  do {
    var laborTypes = ["ENG", "COMP", "COOLER", "PACKMISC", "DT"]
    var wrRoutes = flatten([qad.wo_mstr.wr_route default []]) as Array
    var smLabors = servicemaxRequestData.expenses filter (e) -> (e.lineType == "LABOR")
    var mismatches = laborTypes filter (typeData) ->
      ((wrRoutes filter ((w) -> (w.wr_fis_sort == "LABOR") and (w.wr_ca_int_type == typeData)) reduce ((w, acc=0) -> acc + (w.wr_act_run as Number))) !=
       (smLabors filter ((s) -> s.expenseType == typeData) reduce ((s, acc=0) -> acc + (s.quantity as Number))))
    ---
    sizeOf(mismatches) == 0
  }

fun laborCheckFailures(qad, ticket) =
  do {
      var expCheck = (
          (sizeOf(qad.*wo_mstr.*wr_route.*wr_fis_sort filter ((r) -> r ~= "EXPENSES") default '')  > 0)
      )
    var laborTypes = ["ENG", "COMP", "COOLER", "PACKMISC", "DT"]
    var wrRoutes = flatten(qad.*wo_mstr.*wr_route default []) as Array
    var smLabors = servicemaxRequestData.labor filter (e) -> (e.lineType == "LABOR")
    var errors = if(expCheck)(
        ["Expenses detected for call " ++ ticket.callNumber]
    )
    else (laborTypes map (typeData) ->
      do {
        var qadQty = (wrRoutes filter ((w) -> (w.wr_fis_sort == "LABOR") and (w.wr_ca_int_type == typeData)) reduce ((w, acc=0) -> acc + (w.wr_act_run as Number default 0)))
        var smQty = (smLabors filter ((s) -> s.laborType ~= typeData) reduce ((s, acc=0) -> acc + (s.quantity as Number default 0)))
        ---
        if (qadQty != smQty)
          "Labor total for " ++ typeData ++ " is/are invalid {" ++ (qadQty as String) ++ ", " ++ (smQty as String) ++ "} for " ++ (ticket.callNumber as String)
        else null
      })
    ---
    (errors filter (e) -> e != null) joinBy "; "
  }

fun getQadParts(qad) =(
    do{
        var womastList = qad.*wo_mstr.*wod_det
        ---
        if (!isEmptyOrNull(womastList))
            ((womastList default []) as Array) map (w) -> {
            partType: w.wod_ca_int_type,
            partNumber: w.wod_part,
            serialNumber: w.wod_serial,
            quantity: w.wod_qty_req as Number default 0,
            op: w.wod_op,
            itmLine: w.wod_itm_line
            }
        else []
    }
)

fun getSmParts() =
  servicemaxRequestData.parts map (p) -> {
    partType: p.partType,
    partNumber: p.partNumber,
    serialNumber: p.serialNumber,
    quantity: p.quantity as Number default 0,
    op: p.op,
    itmLine: p.lineType
  }

fun partsCheck(qad, ticket) =
  do {
    var qadParts = getQadParts(qad)
    var smParts = getSmParts()
    var unmatchedQadParts = qadParts filter (q) ->
       (smParts filter (s) -> not (
          q.partType == s.partType and
        q.partNumber == s.partNumber and
        (q.serialNumber default "") == (s.serialNumber default "") and
        q.op == s.op and
        q.itmLine == s.itmLine and
        (
          (q.quantity > 0 and q.quantity <= s.quantity) or
          (q.quantity < 0 and q.quantity >= s.quantity)
        )
      )
      )
    ---
    sizeOf(unmatchedQadParts) == 0
  }

fun partsCheckFailures(qad, ticket) =
  do {
    var qadParts = getQadParts(qad)
    var smParts = getSmParts()
    var errors = (qadParts filter (q) ->
      not (smParts map (s) ->
        q.partType == s.partType and
        q.partNumber == s.partNumber and
        (q.serialNumber default "") == (s.serialNumber default "") and
        q.op == s.op and
        q.itmLine == s.itmLine
      )
    ) map ((q) ->
      "Parts in QAD that are not in the field Service Report for " ++ (ticket.callNumber as String))
      var errorData = (
          errors ++ (qadParts map (q) ->
      do {
        var sm = smParts filter (s) ->
          q.partType == s.partType and
          q.partNumber == s.partNumber and
          (q.serialNumber default "") == (s.serialNumber default "") and
          q.op == s.op and
          q.itmLine == s.itmLine
        var smQty = if (sizeOf(sm) > 0) sm[0].quantity else null
        ---
        if (smQty != null and (
          (q.quantity > 0 and q.quantity > smQty) or
          (q.quantity < 0 and q.quantity < smQty)
        ))
          "Quantities for " ++ q.partNumber ++ " are invalid {" ++ (q.quantity as String) ++ "/" ++ (smQty as String) ++ "} for Op " ++ (q.op as String) ++ ", Itm Line " ++ (q.itmLine as String) ++ " for " ++ (ticket.callNumber as String)
        else null
      }
    ) filter ((e) -> e != null)
      )
    ---
    errorData joinBy "; "
  }

fun headerOnlyMatch(qad) =
  do {
    var hasParts = !isEmptyOrNull(qad.wo_mstr.wod_det)
    var hasLabor = !isEmptyOrNull(qad.wo_mstr.wr_route) and sizeOf((qad.wo_mstr.wr_route default []) as Array filter( (r) -> r.wr_fis_sort == "LABOR") default '')  > 0
    var hasExpenses = !isEmptyOrNull(qad.wo_mstr.wr_route) and sizeOf((qad.wo_mstr.wr_route default []) as Array filter ((r) -> r.wr_fis_sort == "EXPENSES") default '') > 0
    ---
    not hasParts and not hasLabor and not hasExpenses
  }

---
{
  error: 
    if (isEmptyOrNull(qadResponse))
      "No Data Returned for Call " ++ fieldServiceTicket.callNumber
    else if (callInHistoryCannotModify(qadResponse))
      "Call In History and cannot be modified for " ++ fieldServiceTicket.callNumber
    else if (!canModifyCall(qadResponse))
      "Unable to Modify Call in History " ++ fieldServiceTicket.callNumber
    else if (!headerCheck(qadResponse, fieldServiceTicket))
      "Header Check Failed for " ++ headerCheckFailures(qadResponse, fieldServiceTicket) ++ " for " ++ fieldServiceTicket.callNumber
    else if (!laborCheck(qadResponse, fieldServiceTicket))
      laborCheckFailures(qadResponse, fieldServiceTicket)
    else if (!partsCheck(qadResponse, fieldServiceTicket))
      partsCheckFailures(qadResponse, fieldServiceTicket)
    else if (headerOnlyMatch(qadResponse))
      "Header Only Matches for " ++ fieldServiceTicket.callNumber
    else
      null,
//   canModify: canModifyCall(qadResponse),
//   headerMatch: headerCheck(qadResponse, fieldServiceTicket),
//   laborMatch: laborCheck(qadResponse, fieldServiceTicket),
//   partsMatch: partsCheck(qadResponse, fieldServiceTicket)
}
