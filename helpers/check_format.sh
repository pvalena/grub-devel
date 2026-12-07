#!/bin/bash
# Line Width Format Checker
# Verifies all documentation files comply with 120 character line width

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

MAX_WIDTH=120
# awk condition for an over-width line; the review's "For more details, see [..](URL)" line is exempt
# (the URL is not rendered, so its length doesn't matter) -- same rule as helpers/lint-reviews.sh
LONG="length > $MAX_WIDTH && !/^For more details.*\\(https?:\\/\\//"
violations=0
files_with_violations=0

echo "=== Line Width Format Checker (max: $MAX_WIDTH chars) ==="
echo ""

# Function to check a single file
check_file() {
    local file=$1
    local count=$(awk "$LONG" "$file" | wc -l)

    if [ "$count" -gt 0 ]; then
        echo -e "${RED}✗ $file: $count lines over $MAX_WIDTH chars${NC}"
        ((files_with_violations++))
        ((violations+=count))

        # Show first 3 violations
        awk "$LONG {print \"  Line \" NR \": \" substr(\$0, 1, 80) \"...\"}" "$file" | head -3

        if [ "$count" -gt 3 ]; then
            echo "  ... and $((count - 3)) more"
        fi
        echo ""
        return 1
    else
        echo -e "${GREEN}✓ $file${NC}"
        return 0
    fi
}

# Check CLAUDE.md
echo "Core documentation:"
check_file "CLAUDE.md"
check_file "MEMORY.md"
check_file "FACTS.md"
check_file "HANDOVER.md"
echo ""

# Check docs/
echo "Process documentation:"
for file in docs/*.md; do
    if [ -f "$file" ]; then
        check_file "$file"
    fi
done
echo ""

# Review artifacts: per-glob count of non-compliant files
check_group() {
    local label=$1 glob=$2 count=0 bad=0 file
    echo "$label:"
    for file in $glob; do
        [ -f "$file" ] || continue
        ((count++))
        awk "$LONG {exit 1}" "$file" || ((bad++))
    done
    if [ "$bad" -eq 0 ]; then
        echo -e "${GREEN}✓ All $count files compliant${NC}"
    else
        echo -e "${RED}✗ $bad of $count files have violations${NC}"
        echo "  Run: helpers/lint-reviews.sh <id> (per review), or: awk 'length > $MAX_WIDTH' FILE"
        ((files_with_violations+=bad))
    fi
    echo ""
}
check_group "Review files (.md)" "reviews/*.md"
check_group "Reasoning files (_reasoning.txt)" "reviews/*_reasoning.txt"
check_group "Investigation files (_investigation.txt)" "reviews/*_investigation.txt"

# Summary
echo "=== Summary ==="
if [ "$files_with_violations" -eq 0 ]; then
    echo -e "${GREEN}✓ All files compliant with $MAX_WIDTH character width${NC}"
    exit 0
else
    echo -e "${RED}✗ $files_with_violations file(s) with format violations${NC}"
    echo ""
    echo "To check specific file:"
    echo "  awk 'length > $MAX_WIDTH {print NR\": \" \$0}' FILE"
    echo ""
    echo "To find violations in all reviews:"
    echo "  for f in reviews/*.md reviews/*_reasoning.txt; do"
    echo "    awk 'length > $MAX_WIDTH {print FILENAME \":\" NR \": \" substr(\$0,1,80) \"...\"}' \"\$f\""
    echo "  done"
    exit 1
fi
