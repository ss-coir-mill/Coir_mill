import sys, re

path = 'frontend/lib/widgets/asset_dialogs.dart'
with open(path, 'r', encoding='utf-8') as f:
    content = f.read()

# 6. Replace UI section
ui_old_regex = r"const Text\('Cost Breakdown'.*?Total Cost \(₹\) \[Parts \+ Labour \+ Other\]"
ui_new = '''const Text('Cost Breakdown', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.teal)),
                                const SizedBox(height: 12),
                                TextFormField(
                                  controller: _baseCostCtrl,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(labelText: 'Base Cost / Material Cost (₹)', prefixText: '₹ ', border: OutlineInputBorder(), isDense: true),
                                ),
                                const SizedBox(height: 10),
                                TextFormField(
                                  controller: _labourCostCtrl,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(labelText: 'Labour Cost (₹)', prefixText: '₹ ', border: OutlineInputBorder(), isDense: true),
                                ),
                                const SizedBox(height: 10),
                                TextFormField(
                                  controller: _serviceChargesCtrl,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(labelText: 'Service Charges (₹)', prefixText: '₹ ', border: OutlineInputBorder(), isDense: true),
                                ),
                                const SizedBox(height: 10),
                                TextFormField(
                                  controller: _transportationCostCtrl,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(labelText: 'Transportation / Delivery (₹)', prefixText: '₹ ', border: OutlineInputBorder(), isDense: true),
                                ),
                                const SizedBox(height: 10),
                                TextFormField(
                                  controller: _otherChargesCtrl,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(labelText: 'Other Charges (₹)', prefixText: '₹ ', border: OutlineInputBorder(), isDense: true),
                                ),
                                const SizedBox(height: 10),
                                TextFormField(
                                  controller: _otherDetailsCtrl,
                                  maxLines: 2,
                                  decoration: const InputDecoration(labelText: 'Other Details', hintText: 'Additional cost information...', border: OutlineInputBorder(), isDense: true),
                                ),
                                const SizedBox(height: 10),
                                Row(
                                  children: [
                                    Expanded(
                                      child: TextFormField(
                                        controller: _discountCtrl,
                                        keyboardType: TextInputType.number,
                                        decoration: const InputDecoration(labelText: 'Discount (₹)', prefixText: '₹ ', border: OutlineInputBorder(), isDense: true),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: TextFormField(
                                        controller: _taxCtrl,
                                        keyboardType: TextInputType.number,
                                        decoration: const InputDecoration(labelText: 'Tax / GST (₹)', prefixText: '₹ ', border: OutlineInputBorder(), isDense: true),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 16),
                                const Divider(),
                                const SizedBox(height: 16),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),

                        // Total Cost Display
                        TextFormField(
                          controller: _totalCostCtrl,
                          readOnly: true,
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(
                            labelText: 'Total Cost (₹)' '''

content = re.sub(ui_old_regex, ui_new, content, flags=re.DOTALL)

# Add Paid and Pending Amount UI
total_ui_old_regex = r"labelText: 'Total Cost \(₹\)'.*?const SizedBox\(height: 12\),"
total_ui_new = '''labelText: 'Total Cost (₹)',
                            prefixText: '₹ ',
                            border: const OutlineInputBorder(),
                            isDense: true,
                            fillColor: Colors.grey.shade100,
                            filled: true,
                          ),
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Colors.teal.shade900),
                          validator: (v) => (v == null || double.tryParse(v) == null || double.parse(v) <= 0) ? 'Enter valid positive amount' : null,
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: _paidAmountCtrl,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(labelText: 'Paid Amount (₹)', prefixText: '₹ ', border: OutlineInputBorder(), isDense: true),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: TextFormField(
                                controller: _pendingAmountCtrl,
                                readOnly: true,
                                keyboardType: TextInputType.number,
                                decoration: InputDecoration(
                                  labelText: 'Pending Amount (₹)',
                                  prefixText: '₹ ',
                                  border: const OutlineInputBorder(),
                                  isDense: true,
                                  fillColor: Colors.red.shade50,
                                  filled: true,
                                ),
                                style: TextStyle(fontWeight: FontWeight.bold, color: Colors.red.shade900),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),'''

content = re.sub(total_ui_old_regex, total_ui_new, content, flags=re.DOTALL)


with open(path, 'w', encoding='utf-8') as f:
    f.write(content)
print('UI replaced')
